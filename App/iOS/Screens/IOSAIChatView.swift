#if os(iOS)
import SwiftUI
import UIKit
import PhotosUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

@MainActor
private final class ChatScrollTracker {
    var isNearBottom: Bool = true
    var isScrollable: Bool = false
    var isOverscrolledPastBottom: Bool = false
    var anchoredSessionID: String?
}

private struct IOSAIImagePreviewPayload: Identifiable {
    let id = UUID()
    let image: UIImage
    let caption: String?
    let sourceID: String
}

/// Full-screen theater or half-height contextual sheet for the Doki AI companion.
struct IOSAIChatView: View {
    @Bindable var model: AppModel
    var initialPageContext: AIPageContext? = nil
    var isContextSheet: Bool = false
    var isPresentedInSheet: Bool = false
    var zoomNamespace: Namespace.ID? = nil
    var zoomCoordinator: IOSZoomCoordinator? = nil
    var canPullToDismiss: Bool = false
    /// Defers mounting a non-empty message list to the next frame so the glass stage,
    /// floating top chrome, and composer appear instantaneously when tapping the avatar.
    var deferInitialStream: Bool = false
    /// Optional test/preview hook to start a specific message's reasoning panel expanded.
    var initiallyExpandedReasoningMessageID: String? = nil
    /// Optional test/preview hook to open the inline timeline search bar initially.
    var initiallyOpenSearchOverlay: Bool = false
    /// Optional test/preview hook to prefill the inline timeline search query.
    var initialSearchQuery: String = ""
    var onClose: () -> Void
    var onOpenSettings: () -> Void
    var onNavigateRoute: ((AppRoute) -> Void)? = nil
    var onExpandFullScreen: (() -> Void)? = nil
    /// Root hook so explicitly clearing the page banner also clears the staged
    /// initial context and the conversation's remembered work association.
    var onClearPageContext: (() -> Void)? = nil
    /// Root hook for clearing only the staged initial context (e.g. when starting
    /// a new chat or picking another conversation) without erasing the previous
    /// conversation's remembered work association.
    var onClearStagedContext: (() -> Void)? = nil
    /// Root hook when the user manually attaches or switches context from the picker.
    var onSelectPageContext: ((AIPageContext) -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    @Namespace private var aiSheetZoom

    @State private var inputText = ""
    @State private var showSearchOverlay: Bool
    @State private var chatHeaderHeight: CGFloat = 76
    @State private var pendingScrollTargetMessageID: String?
    @State private var highlightedMessageID: String?
    @State private var highlightClearTask: Task<Void, Never>?
    @State private var showPersonaSheet = false
    @State private var showContextPickerSheet = false
    @State private var personaSheetZoomSource = "ai-sheet-header-menu"
    @State private var showModelPickerSheet = false
    @State private var showInlineSettings = false
    @State private var subscriptionPreviewQueue: [AISourceCandidateCardData] = []
    @State private var activePreviewCandidate: AISourceCandidateCardData?
    @State private var lastSubscriptionCommitted = false
    @State private var isAutoFollowEnabled = true
    @State private var lastScrolledConversationID: String?
    @State private var didApplyInitialContext = false
    @State private var subscriptionQueueTask: Task<Void, Never>?
    @State private var scrollPhase: ScrollPhase = .idle
    @State private var isAwayFromBottom = false
    @State private var scrollTracker = ChatScrollTracker()
    @State private var pendingAutoScrollTask: Task<Void, Never>?
    @State private var pendingOverscrollClampTask: Task<Void, Never>?
    @State private var lastAutoScrollAt: ContinuousClock.Instant = .now
    @State private var pendingReviewDraft: AIReviewDraftCardData?
    @State private var copiedMessageID: String?
    @State private var editingMessage: AIMessageRecord?
    @State private var quotedReplyText: String?
    @State private var stagedAttachment: AIImageAttachment?
    @State private var stagedThumbnail: UIImage?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var imagePreviewPayload: IOSAIImagePreviewPayload?
    @State private var isPreparingPhoto = false
    @State private var pullDismissOffset: CGFloat = 0
    @State private var isMessageStreamReady: Bool
    @State private var isMessageStreamVisible: Bool
    @State private var visibleMessageLimit: Int = Self.initialVisibleMessageLimit
    @State private var baselineMessageIDs: Set<String>
    @State private var sendHapticTrigger = 0
    @State private var dismissHapticTrigger = 0
    @State private var richCardHapticTrigger = 0
    @FocusState private var isInputFocused: Bool

    init(
        model: AppModel,
        initialPageContext: AIPageContext? = nil,
        isContextSheet: Bool = false,
        isPresentedInSheet: Bool = false,
        zoomNamespace: Namespace.ID? = nil,
        zoomCoordinator: IOSZoomCoordinator? = nil,
        canPullToDismiss: Bool = false,
        deferInitialStream: Bool = false,
        initiallyExpandedReasoningMessageID: String? = nil,
        initiallyOpenSearchOverlay: Bool = false,
        initialSearchQuery: String = "",
        onClose: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onNavigateRoute: ((AppRoute) -> Void)? = nil,
        onExpandFullScreen: (() -> Void)? = nil,
        onClearPageContext: (() -> Void)? = nil,
        onClearStagedContext: (() -> Void)? = nil,
        onSelectPageContext: ((AIPageContext) -> Void)? = nil
    ) {
        self._model = Bindable(model)
        self.initialPageContext = initialPageContext
        self.isContextSheet = isContextSheet
        self.isPresentedInSheet = isPresentedInSheet
        self.zoomNamespace = zoomNamespace
        self.zoomCoordinator = zoomCoordinator
        self.canPullToDismiss = canPullToDismiss
        self.deferInitialStream = deferInitialStream
        self.initiallyExpandedReasoningMessageID = initiallyExpandedReasoningMessageID
        self.initiallyOpenSearchOverlay = initiallyOpenSearchOverlay
        self.initialSearchQuery = initialSearchQuery
        self.onClose = onClose
        self.onOpenSettings = onOpenSettings
        self.onNavigateRoute = onNavigateRoute
        self.onExpandFullScreen = onExpandFullScreen
        self.onClearPageContext = onClearPageContext
        self.onClearStagedContext = onClearStagedContext
        self.onSelectPageContext = onSelectPageContext
        self._showSearchOverlay = State(initialValue: initiallyOpenSearchOverlay)
        let streamInitiallyReady = !deferInitialStream || !model.ai.hasSubstantiveMessages
        self._isMessageStreamReady = State(initialValue: streamInitiallyReady)
        self._isMessageStreamVisible = State(initialValue: streamInitiallyReady)
        self._baselineMessageIDs = State(initialValue: Set(model.ai.messages.map(\.id)))
    }

    private var ai: AICompanionModel { model.ai }
    private var activePersona: AIPersona { ai.activePersona }
    private var currentContext: AIPageContext? { ai.activePageContext }
    private var isMultiPersonaConversation: Bool {
        if ai.teaPartySecondPersonaID != nil { return true }
        let distinctAssistantPersonas = Set(
            ai.messages
                .filter { $0.role == .assistant }
                .compactMap(\.personaID)
                .filter { !$0.isEmpty }
        )
        return distinctAssistantPersonas.count > 1
    }

    private let defaultStarterPrompts: [(icon: String, title: String, prompt: String)] = [
        ("sparkles.tv.fill", "今晚有什么更新？", "帮我查一下今天有哪些动画放送更新，有没有我在追的？"),
        ("globe", "帮我找在线片源", "帮我联网找几个能看新番的公开聚合订阅链接，先在本地实测校验再发我"),
        ("magnifyingglass", "站内查番与厂牌", "帮我查一下京阿尼的代表作，推荐几部高分作品"),
        ("brain.head.profile", "我的追番清单", "看看我目前「在看」清单里有哪些番，给我聊聊看番建议")
    ]

    private var pullDismissProgress: CGFloat {
        IOSAIMotion.dismissProgress(for: pullDismissOffset)
    }

    private func toggleSearchOverlay() {
        isInputFocused = false
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .easeOut(duration: 0.20)) {
            showSearchOverlay.toggle()
        }
    }

    private func closeSearchOverlay() {
        guard showSearchOverlay else { return }
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .easeOut(duration: 0.18)) {
            showSearchOverlay = false
        }
    }

    private func jumpToTimelineMessage(_ target: AIMessageRecord) {
        closeSearchOverlay()
        isAutoFollowEnabled = false
        if let idx = ai.messages.firstIndex(where: { $0.id == target.id }) {
            let neededFromTail = ai.messages.count - idx + 6
            if neededFromTail > visibleMessageLimit {
                visibleMessageLimit = neededFromTail
            }
        }
        pendingScrollTargetMessageID = target.id
    }

    private var scrollSessionID: String {
        ai.activeConversationID ?? AICompanionModel.unifiedConversationID
    }

    var body: some View {
        ZStack {
            // Keep the full-bleed glass stage pinned to screen edges at 1.0 scale so
            // open/close and pull-to-dismiss animations never expose white window gutters.
            IOSAIGlassStage(
                scheme: scheme,
                pureBlack: pureBlack,
                reduceTransparency: reduceTransparency,
                isStreamingActive: ai.isStreaming
            )
            .opacity(pullDismissOffset > 0 ? Double(1 - pullDismissProgress * 0.55) : 1)

            Group {
                if !ai.isActiveProviderReady {
                    unconfiguredEmptyState
                } else if !ai.hasSubstantiveMessages {
                    readyEmptyState
                } else if isMessageStreamReady {
                    messageList
                        .opacity(isMessageStreamVisible ? 1 : 0)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .top, spacing: 0) {
                floatingTopChrome
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                floatingComposerBar
                    .opacity(showSearchOverlay ? 0 : 1)
                    .allowsHitTesting(!showSearchOverlay)
            }
            .ignoresSafeArea(.keyboard, edges: showSearchOverlay ? .bottom : [])
            .scaleEffect(
                pullDismissOffset > 0 && !reduceMotion ? max(0.94, 1 - pullDismissProgress * 0.06) : 1,
                anchor: .top
            )
            .offset(y: pullDismissOffset > 0 ? pullDismissOffset * 0.68 : 0)
            .opacity(pullDismissOffset > 0 ? Double(1 - pullDismissProgress * 0.34) : 1)

            // Render inline timeline search as an independent top overlay instead of inside
            // `.safeAreaInset(edge: .top)` so opening/typing/filtering never reflows the
            // 30-row message stream or re-blurs `IOSAIEdgeBlurVeil` on every frame.
            if showSearchOverlay {
                ZStack(alignment: .top) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            closeSearchOverlay()
                        }
                        .padding(.top, chatHeaderHeight)
                        .ignoresSafeArea(edges: .bottom)
                        .accessibilityHidden(true)

                    IOSAIChatInlineSearchPanel(
                        ai: ai,
                        initialQuery: initialSearchQuery,
                        autoFocus: !initiallyOpenSearchOverlay,
                        onSelectResult: { hit in
                            jumpToTimelineMessage(hit)
                        },
                        onDismiss: closeSearchOverlay
                    )
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                    .padding(.top, chatHeaderHeight + 6)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading))
                    )
                }
                .zIndex(4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .images)
        .sheet(isPresented: $showPersonaSheet) {
            IOSAIPersonaSheet(model: model) {
                showPersonaSheet = false
            }
            .presentationDetents([.large])
            .presentationBackground(.clear)
            .iosAISheetZoomDestination(
                sourceID: personaSheetZoomSource,
                in: aiSheetZoom,
                reduceMotion: reduceMotion
            )
        }
        .sheet(isPresented: $showContextPickerSheet) {
            IOSAIContextPickerSheet(
                model: model,
                currentContext: currentContext,
                onSelect: { context in
                    ai.stagePageContext(context)
                    onSelectPageContext?(context)
                    showContextPickerSheet = false
                },
                onClear: {
                    if let onClearPageContext {
                        onClearPageContext()
                    } else {
                        ai.clearPageContext()
                    }
                    showContextPickerSheet = false
                },
                onDismiss: {
                    showContextPickerSheet = false
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(.clear)
        }
        .sheet(isPresented: $showModelPickerSheet) {
            IOSAIModelPickerSheet(ai: ai) {
                showModelPickerSheet = false
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(.clear)
            .iosAISheetZoomDestination(
                sourceID: "ai-sheet-header-menu",
                in: aiSheetZoom,
                reduceMotion: reduceMotion
            )
        }
        .sheet(isPresented: $showInlineSettings) {
            NavigationStack {
                SharedAISettingsView(model: model)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") { showInlineSettings = false }
                                .fontWeight(.semibold)
                        }
                    }
            }
            .tint(nil)
            .presentationBackground(.clear)
        }
        .sheet(item: $activePreviewCandidate, onDismiss: {
            if lastSubscriptionCommitted {
                lastSubscriptionCommitted = false
                advanceSubscriptionPreviewQueue()
            } else {
                subscriptionPreviewQueue.removeAll()
            }
        }) { candidate in
            SourceSubscriptionImportSheet(
                model: model,
                initialURL: candidate.url,
                initialName: candidate.suggestedName
            ) { sub in
                lastSubscriptionCommitted = true
                model.showToast("已添加订阅：\(sub.name)")
            }
        }
        .sheet(item: $pendingReviewDraft) { draft in
            if !draft.subjectID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let subject = model.subject(id: draft.subjectID) {
                SharedCollectionEditorSheet(
                    model: model,
                    subject: subject,
                    prefilledComment: draft.draftText,
                    prefilledRate: draft.suggestedRate,
                    prefilledTags: draft.tags
                )
                .dokiToastOverlay(model: model)
            } else {
                Text("未能定位到该番剧，已取消回填。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
        .fullScreenCover(item: $imagePreviewPayload) { payload in
            IOSAIImageLightboxView(
                image: payload.image,
                caption: payload.caption,
                onDismiss: {
                    imagePreviewPayload = nil
                }
            )
            .iosAISheetZoomDestination(
                sourceID: payload.sourceID,
                in: aiSheetZoom,
                reduceMotion: reduceMotion
            )
        }
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            Task { @MainActor in
                defer { selectedPhotoItem = nil }
                isPreparingPhoto = true
                defer { isPreparingPhoto = false }
                guard let raw = try? await item.loadTransferable(type: Data.self),
                      let uiImage = UIImage(data: raw) else {
                    model.showToast("无法读取这张图片，换一张再试试")
                    return
                }
                let profile = ai.activeProfile
                let willUseVision = profile.currentModelDescriptor.supportsVision || profile.providerKind == .deepseek
                guard let attachment = await IOSPlayerFrameBridge.prepareAttachment(
                    from: uiImage,
                    caption: nil,
                    needsOCRFallback: !willUseVision
                ) else {
                    model.showToast("图片压缩失败，请重试")
                    return
                }
                withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                    stagedAttachment = attachment
                    stagedThumbnail = uiImage
                }
            }
        }
        .sheet(item: $editingMessage) { msg in
            IOSAIEditMessageSheet(
                message: msg,
                scheme: scheme,
                onCancel: { editingMessage = nil },
                onSubmit: { updated in
                    let targetID = msg.id
                    editingMessage = nil
                    isAutoFollowEnabled = true
                    _ = ai.editAndResendMessage(targetID, newText: updated)
                }
            )
            .id(msg.id)
            .presentationDetents([.medium])
        }
        .task {
            if !isMessageStreamReady {
                await Task.yield()
                // Mount ScrollView outside any animation transaction so LazyVStack +
                // defaultScrollAnchor computes initial contentOffset without animated
                // geometry interpolation, then fade only opacity.
                isMessageStreamReady = true
                if reduceMotion {
                    isMessageStreamVisible = true
                } else {
                    withAnimation(.easeOut(duration: 0.14)) {
                        isMessageStreamVisible = true
                    }
                }
            }
        }
        .onAppear {
            ai.reloadForCurrentScopeIfNeeded()
            baselineMessageIDs = Set(ai.messages.map(\.id))
            if !didApplyInitialContext {
                didApplyInitialContext = true
                if let initialPageContext, ai.activePageContext == nil {
                    ai.activePageContext = initialPageContext
                } else if initialPageContext == nil {
                    ai.restoreActiveConversationContextIfNeeded()
                }
            }
        }
        .onChange(of: ai.activeConversationID) { _, _ in
            baselineMessageIDs = Set(ai.messages.map(\.id))
            visibleMessageLimit = Self.initialVisibleMessageLimit
            scrollTracker.anchoredSessionID = nil
        }
        .onChange(of: ai.messages.isEmpty) { _, isEmpty in
            if isEmpty {
                lastScrolledConversationID = nil
                scrollTracker.anchoredSessionID = nil
                visibleMessageLimit = Self.initialVisibleMessageLimit
                baselineMessageIDs = []
            }
        }
        .onChange(of: ai.isStreaming) { wasStreaming, isStreaming in
            if wasStreaming && !isStreaming, let last = ai.messages.last, !last.richCards.isEmpty {
                richCardHapticTrigger &+= 1
            }
        }
        .onDisappear {
            subscriptionQueueTask?.cancel()
            subscriptionQueueTask = nil
            highlightClearTask?.cancel()
            highlightClearTask = nil
            pullDismissOffset = 0
        }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.65), trigger: sendHapticTrigger)
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: dismissHapticTrigger)
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.45), trigger: richCardHapticTrigger)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .tint(Color.primary)
        .accessibilityIdentifier("ios-ai-chat-root")
    }

    // MARK: - Floating Top Chrome

    private var floatingTopChrome: some View {
        VStack(spacing: 4) {
            chatHeader
                .onGeometryChange(for: CGFloat.self) { geo in
                    ceil(geo.size.height)
                } action: { _, newHeight in
                    if newHeight > 0 && abs(chatHeaderHeight - newHeight) > 1 {
                        chatHeaderHeight = newHeight
                    }
                }

            if let ctx = currentContext {
                contextBanner(ctx)
                    .opacity(showSearchOverlay ? 0 : 1)
                    .allowsHitTesting(!showSearchOverlay)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .top).combined(with: .opacity)
                    )
            }
        }
        .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: currentContext != nil)
        .animation(IOSAIMotion.animation(.stage, reduceMotion: reduceMotion), value: isContextSheet)
        .background(
            IOSAIEdgeBlurVeil(
                edge: .top,
                scheme: scheme,
                pureBlack: pureBlack,
                reduceTransparency: reduceTransparency
            )
            .ignoresSafeArea(edges: .top)
        )
        .simultaneousGesture(headerPullDismissGesture)
    }

    private var headerPullDismissGesture: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                guard canPullToDismiss, !isContextSheet else { return }
                let dy = value.translation.height
                let dx = abs(value.translation.width)
                guard dy > 0, dy > dx * 1.1 else { return }
                pullDismissOffset = dy
            }
            .onEnded { value in
                guard canPullToDismiss, !isContextSheet, pullDismissOffset > 0 else { return }
                if IOSAIMotion.shouldDismiss(
                    translationY: value.translation.height,
                    predictedEndY: value.predictedEndTranslation.height
                ) {
                    dismissHapticTrigger &+= 1
                    isInputFocused = false
                    pullDismissOffset = 0
                    onClose()
                } else {
                    withAnimation(IOSAIMotion.animation(.gesture, reduceMotion: reduceMotion)) {
                        pullDismissOffset = 0
                    }
                }
            }
    }

    // MARK: - Chat Header

    private var chatHeader: some View {
        let avatarSize: CGFloat = isContextSheet ? 44 : 58
        let buttonTopOffset: CGFloat = max(0, (avatarSize - 44) / 2)

        return ZStack(alignment: .top) {
            HStack(alignment: .center, spacing: 10) {
                Button {
                    toggleSearchOverlay()
                } label: {
                    Image(systemName: showSearchOverlay ? "xmark" : "magnifyingglass")
                        .font(.system(size: showSearchOverlay ? 15.5 : 17, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(showSearchOverlay ? IOSPalette.accent : Color.primary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IOSAIPressableStyle(pressedScale: 0.90))
                .disabled(!ai.hasSubstantiveMessages && !showSearchOverlay)
                .opacity((!ai.hasSubstantiveMessages && !showSearchOverlay) ? 0.42 : 1)
                .iosDetailGlassSurface(
                    in: Circle(),
                    interactive: true,
                    reduceTransparency: reduceTransparency,
                    scheme: scheme
                )
                .accessibilityLabel(showSearchOverlay ? "关闭搜索" : "搜索聊天记录")
                .accessibilityIdentifier("ios-ai-search-button")

                Spacer(minLength: 0)

                HStack(spacing: 0) {
                    if isContextSheet, let onExpandFullScreen {
                        Button(action: onExpandFullScreen) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.primary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IOSAIPressableStyle(pressedScale: 0.90))
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        .accessibilityLabel("全屏展开")
                        .accessibilityIdentifier("ios-ai-expand-fullscreen")
                    } else {
                        Button {
                            closeSearchOverlay()
                            onClearStagedContext?()
                            isAutoFollowEnabled = true
                            ai.startNewTopic(context: nil)
                            isInputFocused = false
                        } label: {
                            Image(systemName: "plus.bubble")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(.primary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IOSAIPressableStyle(pressedScale: 0.90))
                        .disabled(!ai.hasSubstantiveMessages || ai.hasTrailingTopicDivider || ai.isStreaming)
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        .accessibilityLabel("开启新话题")
                        .accessibilityIdentifier("ios-ai-new-topic-button")
                    }

                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(IOSAIPressableStyle(pressedScale: 0.90))
                    .accessibilityLabel("关闭")
                    .accessibilityIdentifier("ios-ai-close-button")
                }
                .iosDetailGlassSurface(
                    in: Capsule(),
                    interactive: false,
                    reduceTransparency: reduceTransparency,
                    scheme: scheme
                )
            }
            .padding(.top, buttonTopOffset)

            headerPersonaAndModelMenu(avatarSize: avatarSize)
        }
        .padding(.horizontal, IOSMetrics.horizontalPadding)
        .padding(.top, isPresentedInSheet ? (isContextSheet ? 10 : 16) : 4)
        .padding(.bottom, 6)
    }

    // MARK: - Context Banner (Floating Liquid Glass Pill)

    private func contextBanner(_ ctx: AIPageContext) -> some View {
        let linkedSubject: Subject? = {
            if case .subject(let subjectID, _, _, _, _, _, _, _, _) = ctx {
                return model.subject(id: subjectID)
            }
            return nil
        }()
        let studioLogoURL: URL? = {
            if case .studio(let curatedID, _, _, _) = ctx {
                return CuratedStudioLogo.url(for: curatedID)
            }
            return nil
        }()
        let titleText: String = {
            switch ctx {
            case .subject(_, let title, _, _, _, _, _, _, _): return title
            case .studio(_, _, let name, _): return name
            case .credit(_, _, let name, _, _): return name
            case .broadcast(_, let dateLabel, _): return "\(dateLabel)放送日程"
            case .player(_, let subjectTitle, _, let episodeLabel, _, _, _):
                return "\(subjectTitle) · \(episodeLabel)"
            }
        }()
        let kindLabel: String = {
            switch ctx {
            case .subject: "当前作品"
            case .studio: "当前厂牌"
            case .credit(_, let isCharacter, _, _, _): isCharacter ? "当前角色" : "当前影人"
            case .broadcast: "当前放送"
            case .player: "正在播放"
            }
        }()
        let iconName: String = {
            switch ctx {
            case .subject: "tv"
            case .studio: "building.2.fill"
            case .credit(_, let isCharacter, _, _, _): isCharacter ? "sparkles.rectangle.stack.fill" : "person.crop.circle.fill"
            case .broadcast: "calendar.badge.clock"
            case .player: "play.rectangle.fill"
            }
        }()
        let subtitle = ctx.badgeSubtitle(allowingProgress: ai.allowProgressContext)

        return HStack(spacing: 9) {
            Button {
                isInputFocused = false
                showContextPickerSheet = true
            } label: {
                HStack(spacing: 9) {
                    if let linkedSubject,
                       (linkedSubject.preferredCardPosterURL != nil || linkedSubject.posterAsset != nil) {
                        DokiArtworkView(
                            assetName: linkedSubject.posterAsset,
                            title: linkedSubject.title,
                            accentHex: linkedSubject.accentHex,
                            contentMode: .fill,
                            remoteURL: linkedSubject.preferredCardPosterURL,
                            pixelLimit: 120,
                            placeholderStyle: .poster
                        )
                        .frame(width: 26, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                        }
                    } else if let studioLogoURL {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(IOSPalette.accent.opacity(scheme == .dark ? 0.20 : 0.11))
                            DokiArtworkView(
                                assetName: nil,
                                title: titleText,
                                accentHex: "EC4899",
                                contentMode: .fit,
                                remoteURL: studioLogoURL,
                                pixelLimit: 120,
                                placeholderStyle: .poster
                            )
                            .padding(4)
                        }
                        .frame(width: 30, height: 30)
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(IOSPalette.accent.opacity(scheme == .dark ? 0.22 : 0.12))
                            Image(systemName: iconName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(IOSPalette.accent)
                        }
                        .frame(width: 30, height: 30)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(titleText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        HStack(spacing: 4) {
                            Text(kindLabel)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(IOSPalette.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    IOSPalette.accent.opacity(scheme == .dark ? 0.22 : 0.11),
                                    in: Capsule()
                                )
                            if let subtitle, !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换关联上下文")
            .accessibilityIdentifier("ios-ai-switch-context-button")

            Rectangle()
                .fill(Color.primary.opacity(scheme == .dark ? 0.14 : 0.08))
                .frame(width: 0.75, height: 18)

            Button {
                withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                    if let onClearPageContext {
                        onClearPageContext()
                    } else {
                        ai.clearPageContext()
                    }
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(scheme == .dark ? 0.10 : 0.06), in: Circle())
            }
            .buttonStyle(IOSAIPressableStyle(pressedScale: 0.90))
            .accessibilityLabel("清除页面上下文")
            .accessibilityIdentifier("ios-ai-clear-context-button")
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    scheme == .dark
                        ? Color(white: 0.15).opacity(reduceTransparency ? 1.0 : 0.94)
                        : Color.white.opacity(reduceTransparency ? 1.0 : 0.95)
                )
        )
        .iosDetailGlassSurface(
            in: RoundedRectangle(cornerRadius: 18, style: .continuous),
            interactive: false,
            reduceTransparency: reduceTransparency,
            scheme: scheme
        )
        .shadow(
            color: Color.black.opacity(scheme == .dark ? 0.28 : 0.08),
            radius: 10,
            y: 2
        )
        .padding(.horizontal, IOSMetrics.horizontalPadding)
        .padding(.top, 2)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ios-ai-context-banner")
    }

    // MARK: - Header Persona & Model Selector

    private static let inlineMenuItemThreshold = 8

    private func headerPersonaAndModelMenu(avatarSize: CGFloat) -> some View {
        let models = ai.activeProfile.effectiveModels
        let currentModelLabel = compactModelName(ai.activeProfile.currentModelDescriptor)

        return Menu {
            Section {
                Menu {
                    ForEach(ai.personas.prefix(Self.inlineMenuItemThreshold)) { persona in
                        Button {
                            ai.selectPersona(persona.id)
                        } label: {
                            Label(
                                persona.name,
                                systemImage: persona.id == activePersona.id ? "checkmark" : "person.crop.circle"
                            )
                        }
                    }

                    Divider()

                    Button {
                        isInputFocused = false
                        personaSheetZoomSource = "ai-sheet-header-menu"
                        showPersonaSheet = true
                    } label: {
                        Label(
                            ai.personas.count > Self.inlineMenuItemThreshold
                                ? "全部角色与契约库（\(ai.personas.count) 位）…"
                                : "角色契约库…",
                            systemImage: "person.crop.circle.badge.plus"
                        )
                    }
                } label: {
                    Label("切换看板娘 · \(activePersona.name)", systemImage: "person.crop.circle")
                }

                if ai.personas.count >= 2 {
                    Menu {
                        Button {
                            ai.teaPartySecondPersonaID = nil
                        } label: {
                            Label(
                                "单人对话",
                                systemImage: ai.teaPartySecondPersonaID == nil ? "checkmark" : "person"
                            )
                        }

                        ForEach(ai.personas.filter { $0.id != activePersona.id }) { partner in
                            Button {
                                ai.teaPartySecondPersonaID = partner.id
                            } label: {
                                Label(
                                    partner.name,
                                    systemImage: ai.teaPartySecondPersonaID == partner.id
                                        ? "checkmark"
                                        : "person.fill"
                                )
                            }
                        }
                    } label: {
                        Label("双人茶话会", systemImage: "person.2")
                    }
                }

                creativePlaySubmenu
            }

            Section {
                if models.count <= Self.inlineMenuItemThreshold {
                    Menu {
                        ForEach(models) { descriptor in
                            Button {
                                ai.updateActiveProfile { $0.modelID = descriptor.id }
                            } label: {
                                Label(
                                    compactModelName(descriptor),
                                    systemImage: descriptor.id == ai.activeProfile.modelID ? "checkmark" : "cpu"
                                )
                            }
                        }

                        if ai.activeProfile.providerKind.supportsModelDiscovery {
                            Divider()
                            Button {
                                Task { await ai.refreshModelsForActiveProfile() }
                            } label: {
                                Label("刷新模型列表", systemImage: "arrow.clockwise")
                            }
                        }
                    } label: {
                        Label("模型 · \(currentModelLabel)", systemImage: "cpu")
                    }
                } else {
                    Button {
                        isInputFocused = false
                        showModelPickerSheet = true
                    } label: {
                        Label("模型 · \(currentModelLabel)（\(models.count)）…", systemImage: "cpu")
                    }
                }

                if ai.activeProfile.providerKind != .appleFoundation {
                    Button {
                        ai.updateActiveProfile { $0.thinkingEnabled.toggle() }
                    } label: {
                        Label(
                            ai.activeProfile.thinkingEnabled ? "深度思考 · 开" : "深度思考 · 关",
                            systemImage: ai.activeProfile.thinkingEnabled
                                ? "brain.head.profile.fill"
                                : "brain.head.profile"
                        )
                    }
                }

                Menu {
                    ForEach(AIProviderKind.allCases) { kind in
                        Button {
                            ai.selectProvider(kind)
                        } label: {
                            Label(
                                kind.displayName,
                                systemImage: kind == ai.activeProfile.providerKind ? "checkmark" : "server.rack"
                            )
                        }
                    }
                } label: {
                    Label("切换供应商 · \(ai.activeProfile.providerKind.displayName)", systemImage: "arrow.triangle.2.circlepath")
                }
            }

            Section {
                Button {
                    isInputFocused = false
                    showInlineSettings = true
                } label: {
                    Label("模型与 API 设置…", systemImage: "slider.horizontal.3")
                }
            }
        } label: {
            let teaPartyPartner = ai.teaPartySecondPersonaID.flatMap { id in
                ai.personas.first(where: { $0.id == id })
            }
            VStack(spacing: isContextSheet ? -7 : -10) {
                ZStack {
                    if let partner = teaPartyPartner {
                        IOSAIAvatar(persona: partner, size: avatarSize * 0.62)
                            .overlay(
                                Circle().stroke(
                                    scheme == .dark ? Color.white.opacity(0.22) : Color.white.opacity(0.95),
                                    lineWidth: 1.5
                                )
                            )
                            .shadow(
                                color: Color.black.opacity(scheme == .dark ? 0.28 : 0.10),
                                radius: 5,
                                y: 2
                            )
                            .offset(x: avatarSize * 0.44, y: 2)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .asymmetric(
                                        insertion: .scale(scale: 0.6).combined(with: .opacity),
                                        removal: .scale(scale: 0.6).combined(with: .opacity)
                                    )
                            )
                    }

                    IOSAIAvatarAuraRing(size: avatarSize, isActive: ai.isStreaming)

                    IOSAIAvatar(persona: activePersona, size: avatarSize)
                        .id(activePersona.id)
                        .overlay(
                            Circle().stroke(
                                scheme == .dark ? Color.white.opacity(0.18) : Color.white.opacity(0.95),
                                lineWidth: isContextSheet ? 1.5 : 2
                            )
                        )
                        .shadow(
                            color: Color.black.opacity(scheme == .dark ? 0.30 : 0.09),
                            radius: 8,
                            y: 3
                        )
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .scale(scale: 0.88).combined(with: .opacity)
                        )
                }
                .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: activePersona.id)
                .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: teaPartyPartner?.id)

                Text(headerBadgeTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(
                        Capsule().fill(
                            scheme == .dark
                                ? Color(white: 0.16).opacity(reduceTransparency ? 1.0 : 0.72)
                                : Color.white.opacity(reduceTransparency ? 1.0 : 0.78)
                        )
                    )
                    .iosDetailGlassSurface(
                        in: Capsule(),
                        interactive: true,
                        reduceTransparency: reduceTransparency,
                        scheme: scheme
                    )
                    .shadow(
                        color: Color.black.opacity(scheme == .dark ? 0.28 : 0.08),
                        radius: 6,
                        y: 2
                    )
                    .fixedSize(horizontal: true, vertical: false)
                    .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: headerBadgeTitle)
            }
            .contentShape(Rectangle())
        }
        .iosAISheetZoomSource(id: "ai-sheet-header-menu", in: aiSheetZoom)
        .accessibilityLabel("\(activePersona.name)，\(headerModelSubtitle)")
        .accessibilityHint("切换看板娘、模型与玩法")
        .accessibilityIdentifier("ios-ai-model-menu")
    }

    @ViewBuilder
    private var creativePlaySubmenu: some View {
        Menu {
            creativePlayButtons
        } label: {
            Label("创意玩法", systemImage: "sparkles")
        }
    }

    @ViewBuilder
    private var creativePlayButtons: some View {
        Button {
            sendPrompt("给我播报一份今天的追更早报吧，看看今晚我追的番和热门新番更新！")
        } label: {
            Label("今日追更早报", systemImage: "newspaper")
        }
        .disabled(!ai.isActiveProviderReady)

        Button {
            sendPrompt("帮我生成一份我的月度宅力报告，统计已看、在追与口味基因！")
        } label: {
            Label("月度宅力报告", systemImage: "chart.bar.xaxis")
        }
        .disabled(!ai.isActiveProviderReady)

        Button {
            sendPrompt("按我的追番口味画像，帮我推荐几部还没看过的电子榨菜下饭番！")
        } label: {
            Label("电子榨菜片单", systemImage: "wand.and.stars")
        }
        .disabled(!ai.isActiveProviderReady)

        Button {
            sendPrompt("我们来玩「片荒猜番小游戏」吧！你先从站内选一部高分番剧给出 3 条不剧透的线索让我猜！")
        } label: {
            Label("片荒猜番", systemImage: "gamecontroller")
        }
        .disabled(!ai.isActiveProviderReady)

        Button {
            sendPrompt("我想用模糊记忆找一部很久以前看过的番，请先问我 3 个最关键的记忆线索，帮我锁定番名！")
        } label: {
            Label("记忆寻番", systemImage: "magnifyingglass.circle")
        }
        .disabled(!ai.isActiveProviderReady)
    }

    private var headerBadgeTitle: String {
        let raw: String
        if let partnerID = ai.teaPartySecondPersonaID,
           let partner = ai.personas.first(where: { $0.id == partnerID }) {
            raw = "\(activePersona.name) · \(partner.name)"
        } else {
            raw = activePersona.name
        }
        if raw.count > 12 {
            return String(raw.prefix(11)) + "…"
        }
        return raw
    }

    /// Keeps model rows single-line inside the menu: the provider is already the
    /// section title, so drop the repeated "DeepSeek " prefix.
    private func compactModelName(_ descriptor: AIModelDescriptor) -> String {
        let full = descriptor.displayName
        let provider = ai.activeProfile.providerKind.displayName
        if full.hasPrefix(provider + " ") {
            return String(full.dropFirst(provider.count + 1))
        }
        return full
    }

    private var headerModelSubtitle: String {
        var parts = [ai.activeProfile.currentModelDescriptor.displayName]
        if let partnerID = ai.teaPartySecondPersonaID,
           let partner = ai.personas.first(where: { $0.id == partnerID }) {
            parts.append("茶话会 · \(partner.name)")
        } else if ai.activeProfile.thinkingEnabled && ai.activeProfile.providerKind != .appleFoundation {
            parts.append("思考")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Empty States

    private var unconfiguredEmptyState: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: isContextSheet ? 28 : 96)

                VStack(spacing: 8) {
                    Text("连接你的看板娘")
                        .font(.title2.weight(.bold))
                    Text("配置 DeepSeek、OpenAI、Claude、Gemini 或本地 Ollama 后即可畅聊。密钥仅加密保存在本机钥匙串。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .padding(.horizontal, 18)
                }

                VStack(spacing: 12) {
                    Button {
                        showInlineSettings = true
                    } label: {
                        Text("前往配置模型")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: 240)
                            .padding(.vertical, 13)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(IOSPalette.accent)
                    .accessibilityIdentifier("ios-ai-configure-button")

                    Button("在系统设置中打开") {
                        isInputFocused = false
                        onOpenSettings()
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, IOSMetrics.horizontalPadding)
            .padding(.bottom, 40)
        }
        .accessibilityIdentifier("ios-ai-empty-unconfigured")
    }

    private var readyEmptyState: some View {
        ScrollView {
            VStack(spacing: isContextSheet ? 12 : 24) {
                if !isContextSheet {
                    Spacer(minLength: 44)

                    VStack(spacing: 6) {
                        IOSAIEmptyStateGreeting(persona: activePersona)
                        Text(ai.activeProfile.currentModelDescriptor.displayName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .iosAIStaggerEntrance(index: 0)
                } else {
                    HStack(spacing: 6) {
                        Text("快捷提问")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(ai.activeProfile.currentModelDescriptor.displayName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 10)
                    .padding(.horizontal, 2)
                }

                if let ctx = currentContext {
                    promptPanel(
                        prompts: ctx.quickPrompts(allowingProgress: ai.allowProgressContext).map { (icon: "sparkles", title: $0, prompt: $0) }
                    )
                } else {
                    VStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("试试这样问")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4)
                            promptPanel(
                                prompts: defaultStarterPrompts.map { (icon: $0.icon, title: $0.title, prompt: $0.prompt) }
                            )
                        }

                        Button {
                            personaSheetZoomSource = "ai-sheet-persona-cta"
                            showPersonaSheet = true
                        } label: {
                            Label("去角色契约库召唤喜欢的番剧角色", systemImage: "person.crop.circle.badge.plus")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(IOSPalette.accent)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(IOSAIPressableStyle())
                        .iosAISheetZoomSource(id: "ai-sheet-persona-cta", in: aiSheetZoom)
                        .iosAIStaggerEntrance(index: 5)
                        .accessibilityIdentifier("ios-ai-open-persona-cta")
                    }
                }
            }
            .padding(.horizontal, IOSMetrics.horizontalPadding)
            .padding(.bottom, 28)
        }
        .accessibilityIdentifier("ios-ai-empty-ready")
    }

    private func promptPanel(prompts: [(icon: String, title: String, prompt: String)]) -> some View {
        IOSAIPanel(cornerRadius: 24) {
            ForEach(Array(prompts.enumerated()), id: \.offset) { index, item in
                if index > 0 { IOSAIPanelDivider(leadingInset: 50) }
                Button {
                    sendPrompt(item.prompt)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.icon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(IOSPalette.accent)
                            .frame(width: 24)
                        Text(item.title)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(IOSAIPressableStyle())
                .iosAIStaggerEntrance(index: index + 1)
            }
        }
    }

    // MARK: - Message Stream (Soft Bubble Conversation + Rich Cards)

    private struct ChatScrollSnapshot: Equatable {
        let isNearBottom: Bool
        let isAwayFromBottom: Bool
        let isScrollable: Bool
        let isOverscrolledPastBottom: Bool
    }

    private static let initialVisibleMessageLimit = 30
    private static let visibleMessagePageStep = 30

    private var messageList: some View {
        let sessionID = scrollSessionID
        return ScrollViewReader { proxy in
            ZStack(alignment: .bottom) {
                ScrollView {
                    let messages = ai.messages
                    let hiddenCount = max(0, messages.count - visibleMessageLimit)
                    let displayedMessages = hiddenCount > 0
                        ? Array(messages.suffix(visibleMessageLimit))
                        : messages

                    // Use a concrete VStack (with tail windowing for very long histories)
                    // instead of LazyVStack: LazyVStack's per-row height estimation breaks
                    // catastrophically when 45pt user bubbles mix with 1500pt+ rich-card
                    // assistant turns, inflating contentSize and pushing all rows above the
                    // viewport into blank space until the user manually drags.
                    VStack(alignment: .leading, spacing: 0) {
                        if hiddenCount > 0 {
                            HStack {
                                Spacer(minLength: 0)
                                Button {
                                    isAutoFollowEnabled = false
                                    visibleMessageLimit += Self.visibleMessagePageStep
                                } label: {
                                    Label(
                                        "查看更早的 \(hiddenCount) 条消息",
                                        systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90"
                                    )
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule().fill(
                                            IOSAIChatStyle.assistantBubbleFill(
                                                scheme: scheme,
                                                reduceTransparency: reduceTransparency
                                            )
                                        )
                                    )
                                }
                                .buttonStyle(IOSAIPressableStyle(pressedScale: 0.96))
                                Spacer(minLength: 0)
                            }
                            .padding(.bottom, 14)
                        }

                        ForEach(Array(displayedMessages.enumerated()), id: \.element.id) { index, message in
                            let prevRole = index > 0 ? displayedMessages[index - 1].role : nil
                            messageRowView(
                                message: message,
                                prevRole: prevRole,
                                isLastMessage: index == displayedMessages.count - 1
                            )
                        }

                        Color.clear
                            .frame(height: 34)
                            .id("ai-chat-bottom")
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                    .padding(.top, 12)
                }
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .scrollDismissesKeyboard(.interactively)
                .onScrollPhaseChange { _, newPhase in
                    scrollPhase = newPhase
                    if newPhase == .interacting {
                        // Immediately yield control to the user's finger: cancel any
                        // queued auto-follow or settle scroll so we never fight gestures.
                        isAutoFollowEnabled = false
                        pendingAutoScrollTask?.cancel()
                        pendingAutoScrollTask = nil
                        pendingOverscrollClampTask?.cancel()
                        pendingOverscrollClampTask = nil
                    } else if newPhase == .idle && scrollTracker.isNearBottom {
                        isAutoFollowEnabled = true
                    }
                }
                .onScrollGeometryChange(for: ChatScrollSnapshot.self) { geo in
                    let dist = Self.bottomDistance(geometry: geo)
                    return ChatScrollSnapshot(
                        isNearBottom: dist <= Self.reengageAutoFollowThreshold,
                        isAwayFromBottom: dist > 120,
                        isScrollable: Self.isScrollableContent(geometry: geo),
                        isOverscrolledPastBottom: Self.isOverscrolledPastBottom(geometry: geo)
                    )
                } action: { _, newSnap in
                    scrollTracker.isNearBottom = newSnap.isNearBottom
                    scrollTracker.isScrollable = newSnap.isScrollable
                    scrollTracker.isOverscrolledPastBottom = newSnap.isOverscrolledPastBottom
                    if newSnap.isAwayFromBottom != isAwayFromBottom {
                        isAwayFromBottom = newSnap.isAwayFromBottom
                    }
                    if scrollPhase == .interacting || scrollPhase == .decelerating {
                        if !newSnap.isNearBottom {
                            isAutoFollowEnabled = false
                            pendingAutoScrollTask?.cancel()
                            pendingAutoScrollTask = nil
                        }
                    } else if scrollPhase == .idle {
                        if newSnap.isNearBottom {
                            isAutoFollowEnabled = true
                        }
                        if scrollTracker.anchoredSessionID != sessionID {
                            scrollTracker.anchoredSessionID = sessionID
                            lastScrolledConversationID = sessionID
                            if newSnap.isOverscrolledPastBottom {
                                scheduleOverscrollClamp(proxy, isScrollable: newSnap.isScrollable)
                            } else if isAutoFollowEnabled && newSnap.isScrollable && !newSnap.isNearBottom {
                                scheduleInitialBottomAnchor(proxy)
                            }
                        } else if newSnap.isOverscrolledPastBottom {
                            scheduleOverscrollClamp(proxy, isScrollable: newSnap.isScrollable)
                        }
                    }
                }
                .onAppear {
                    if lastScrolledConversationID != sessionID {
                        isAutoFollowEnabled = true
                        isAwayFromBottom = false
                    }
                }
                .onDisappear {
                    pendingAutoScrollTask?.cancel()
                    pendingAutoScrollTask = nil
                    pendingOverscrollClampTask?.cancel()
                    pendingOverscrollClampTask = nil
                }
                .onChange(of: ai.messages.last?.id) { _, _ in
                    if isAutoFollowEnabled && scrollPhase == .idle {
                        scrollToBottom(proxy, animated: !ai.isStreaming)
                    }
                }
                .onChange(of: pendingScrollTargetMessageID) { _, targetID in
                    guard let targetID else { return }
                    pendingScrollTargetMessageID = nil
                    Task { @MainActor in
                        await Task.yield()
                        if reduceMotion {
                            proxy.scrollTo(targetID, anchor: .center)
                        } else {
                            withAnimation(IOSAIMotion.animation(.smooth, reduceMotion: false)) {
                                proxy.scrollTo(targetID, anchor: .center)
                            }
                        }
                        highlightClearTask?.cancel()
                        withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                            highlightedMessageID = targetID
                        }
                        highlightClearTask = Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.8))
                            guard !Task.isCancelled else { return }
                            if highlightedMessageID == targetID {
                                withAnimation(.easeOut(duration: 0.35)) {
                                    highlightedMessageID = nil
                                }
                            }
                        }
                    }
                }
                .onChange(of: ai.messages.last?.richCards.count ?? 0) { _, count in
                    if count > 0 && isAutoFollowEnabled && scrollPhase == .idle {
                        scheduleAutoFollowScroll(proxy, immediate: true, animated: true)
                    }
                }
                .background {
                    // Isolated observer so per-delta ticks only schedule scroll follow
                    // without subscribing the whole `IOSAIChatView` body to `activeStream`.
                    IOSAIStreamAutoFollowObserver(activeStream: ai.activeStream) {
                        if ai.isStreaming {
                            scheduleAutoFollowScroll(proxy)
                        }
                    }
                }

                if isAwayFromBottom && (!isAutoFollowEnabled || scrollPhase == .idle) {
                    Button {
                        isAutoFollowEnabled = true
                        scrollToBottom(proxy, animated: true)
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(IOSAIChatStyle.scrollToBottomForeground(scheme: scheme))
                            .frame(width: 34, height: 34)
                            .background(
                                Circle()
                                    .fill(IOSAIChatStyle.scrollToBottomFill(scheme: scheme))
                                    .overlay(
                                        Circle().strokeBorder(
                                            scheme == .dark
                                                ? Color.white.opacity(0.24)
                                                : Color.white.opacity(0.76),
                                            lineWidth: 0.9
                                        )
                                    )
                                    .shadow(
                                        color: Color.black.opacity(scheme == .dark ? 0.34 : 0.14),
                                        radius: 8,
                                        y: 3
                                    )
                            )
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(IOSAIPressableStyle(pressedScale: 0.90))
                    .padding(.bottom, 14)
                    .accessibilityLabel("回到底部")
                    .accessibilityIdentifier("ios-ai-scroll-to-bottom")
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .scale(scale: 0.86)).combined(with: .move(edge: .bottom))
                    )
                }
            }
            .animation(
                IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion),
                value: isAwayFromBottom && (!isAutoFollowEnabled || scrollPhase == .idle)
            )
        }
        .id(sessionID)
    }

    @ViewBuilder
    private func messageRowView(
        message: AIMessageRecord,
        prevRole: AIRole?,
        isLastMessage: Bool
    ) -> some View {
        if message.isTopicDivider {
            topicDividerRow(
                message: message,
                hasPreviousRow: prevRole != nil,
                isTrailing: isLastMessage
            )
            .id(message.id)
        } else {
            let topGap: CGFloat = {
                guard let prevRole else { return 0 }
                if prevRole == .system { return 12 }
                return prevRole == message.role ? 10 : 18
            }()
            let rowPersona = ai.persona(for: message.personaID)
            let showSpeakerHeader = isMultiPersonaConversation
                || (message.personaID != nil && rowPersona.id != activePersona.id)
            let isNewlyAdded = !baselineMessageIDs.contains(message.id)

            IOSAIMessageRow(
                model: model,
                message: message,
                activeStream: (isLastMessage && message.state == .streaming) ? ai.activeStream : nil,
                persona: rowPersona,
                showSpeakerHeader: showSpeakerHeader,
                fallbackActiveToolStatus: (isLastMessage && message.state == .streaming) ? ai.activeToolStatus : nil,
                scheme: scheme,
                isCopied: copiedMessageID == message.id,
                isSearchHighlighted: highlightedMessageID == message.id,
                animateEntrance: isNewlyAdded,
                initiallyExpandedReasoning: initiallyExpandedReasoningMessageID == message.id,
                zoomNamespace: zoomNamespace,
                zoomCoordinator: zoomCoordinator,
                imageZoomNamespace: aiSheetZoom,
                onCopy: {
                    let copyText: String = {
                        if isLastMessage && message.state == .streaming && ai.activeStream.messageID == message.id {
                            return ai.activeStream.content
                        }
                        return message.visibleText
                    }()
                    UIPasteboard.general.string = copyText
                    withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                        copiedMessageID = message.id
                    }
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        if copiedMessageID == message.id {
                            withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                                copiedMessageID = nil
                            }
                        }
                    }
                },
                onOpenImage: { att, sourceID in
                    if let img = IOSPlayerAttachmentImageCache.image(for: message.id, base64Data: att.base64Data) {
                        imagePreviewPayload = IOSAIImagePreviewPayload(
                            image: img,
                            caption: att.caption,
                            sourceID: sourceID
                        )
                    }
                },
                onRetry: isLastMessage && message.role == .assistant && !ai.isStreaming
                    ? { ai.retryLastMessage() }
                    : nil,
                onToggleStar: message.role == .assistant && message.state != .streaming
                    ? { ai.toggleMessageStar(message.id) }
                    : nil,
                onQuote: message.role == .assistant && message.state != .streaming
                    ? {
                        let snippet = String(message.visibleText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(90))
                        guard !snippet.isEmpty else { return }
                        quotedReplyText = snippet
                        isInputFocused = true
                    }
                    : nil,
                onEdit: message.role == .user && !ai.isStreaming
                    ? {
                        isInputFocused = false
                        editingMessage = message
                    }
                    : nil,
                onDelete: message.state != .streaming
                    ? {
                        withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                            ai.deleteMessage(message.id)
                        }
                    }
                    : nil,
                onNavigate: { route in
                    handleNavigate(route)
                },
                onPlaySubject: { subject in
                    isInputFocused = false
                    if isContextSheet {
                        onClose()
                    }
                    Task { await model.playSubjectFromAI(subject) }
                },
                onPreviewSubscriptions: { selected in
                    beginSubscriptionPreviewQueue(selected)
                },
                onRetrySourceKeyword: { subjectID, keyword in
                    isInputFocused = false
                    onClose()
                    model.applySourceDoctorKeyword(keyword, for: subjectID)
                },
                onRequestSourceSearch: { subjectTitle in
                    sendPrompt("帮我联网找几个能看《\(subjectTitle)》或新番的公开聚合订阅链接，先在本地实测校验再发我")
                },
                onApplyReviewDraft: { draft in
                    isInputFocused = false
                    if model.subject(id: draft.subjectID) != nil {
                        pendingReviewDraft = draft
                    } else {
                        Task {
                            if await model.ensureSubjectLoadedForAI(draft.subjectID) != nil {
                                pendingReviewDraft = draft
                            } else {
                                UIPasteboard.general.string = draft.draftText
                                model.showToast("已复制短评草稿")
                            }
                        }
                    }
                }
            )
            .padding(.top, topGap)
            .id(message.id)
        }
    }

    @ViewBuilder
    private func topicDividerRow(
        message: AIMessageRecord,
        hasPreviousRow: Bool,
        isTrailing: Bool
    ) -> some View {
        let kind = message.topicDividerKind ?? .newTopic
        let iconName: String? = {
            switch kind {
            case .playerWatchAlong: "play.rectangle.fill"
            case .contextSwitch: "sparkles"
            case .newTopic: nil
            }
        }()
        let timeLabel = IOSAIChatTimestamp.compact(for: message.createdAt)
        let displayTitle: String = {
            if kind == .newTopic && message.content == "新话题" {
                return "新话题 · \(timeLabel)"
            }
            return message.content
        }()
        let lineColor = scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)

        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Rectangle()
                    .fill(lineColor)
                    .frame(minWidth: 12, maxWidth: .infinity)
                    .frame(height: 0.5)

                HStack(spacing: 5) {
                    if let iconName {
                        Image(systemName: iconName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(IOSPalette.accent)
                    }
                    Text(displayTitle)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)

                    if isTrailing && !ai.isStreaming {
                        Button {
                            withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                                ai.undoTrailingTopicDivider()
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .padding(.leading, 2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("继续刚才的话题")
                        .accessibilityIdentifier("ios-ai-undo-new-topic-button")
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(
                            reduceTransparency
                                ? IOSPalette.surface(for: scheme)
                                : (scheme == .dark ? Color.white.opacity(0.07) : Color.white.opacity(0.58))
                        )
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(lineColor, lineWidth: 0.5)
                )
                .layoutPriority(1)

                Rectangle()
                    .fill(lineColor)
                    .frame(minWidth: 12, maxWidth: .infinity)
                    .frame(height: 0.5)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("ios-ai-topic-divider-\(message.id)")

            if isTrailing && !ai.isStreaming && kind == .newTopic {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(defaultStarterPrompts.prefix(3), id: \.title) { item in
                            Button {
                                sendPrompt(item.prompt)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: item.icon)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(IOSPalette.accent)
                                    Text(item.title)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(
                                            IOSAIChatStyle.assistantBubbleFill(
                                                scheme: scheme,
                                                reduceTransparency: reduceTransparency
                                            )
                                        )
                                )
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(
                                            IOSAIChatStyle.assistantBubbleBorder(
                                                scheme: scheme,
                                                reduceTransparency: reduceTransparency
                                            ),
                                            lineWidth: 0.55
                                        )
                                )
                            }
                            .buttonStyle(IOSAIPressableStyle(pressedScale: 0.96))
                        }
                    }
                    .padding(.vertical, 2)
                }
                .transition(.opacity)
            }
        }
        .padding(.top, hasPreviousRow ? 22 : 6)
        .padding(.bottom, 4)
    }

    static let reengageAutoFollowThreshold: CGFloat = 24

    /// Computes distance in points from the current scroll position to the true bottom
    /// of the stream (`contentSize.height + contentInsets.bottom`), matching `UIScrollView`'s
    /// `maxContentOffsetY` across top/bottom `safeAreaInset` floating chrome.
    static func bottomDistance(geometry geo: ScrollGeometry) -> CGFloat {
        let validBottom = max(
            geo.contentSize.height + geo.contentInsets.bottom,
            geo.containerSize.height - geo.contentInsets.top
        )
        return max(0, validBottom - geo.visibleRect.maxY)
    }

    static func isOverscrolledPastBottom(geometry geo: ScrollGeometry) -> Bool {
        let validBottom = max(
            geo.contentSize.height + geo.contentInsets.bottom,
            geo.containerSize.height - geo.contentInsets.top
        )
        return geo.visibleRect.maxY > validBottom + 1
    }

    static func isScrollableContent(geometry geo: ScrollGeometry) -> Bool {
        let visibleHeight = max(0, geo.containerSize.height - geo.contentInsets.top - geo.contentInsets.bottom)
        return geo.contentSize.height > visibleHeight + 1
    }

    private func scheduleInitialBottomAnchor(_ proxy: ScrollViewProxy) {
        guard pendingOverscrollClampTask == nil else { return }
        pendingOverscrollClampTask = Task { @MainActor in
            await Task.yield()
            pendingOverscrollClampTask = nil
            guard !Task.isCancelled,
                  scrollPhase == .idle,
                  isAutoFollowEnabled,
                  scrollTracker.isScrollable else { return }
            scrollToBottom(proxy, animated: false)
        }
    }

    private func scheduleOverscrollClamp(_ proxy: ScrollViewProxy, isScrollable: Bool) {
        guard pendingOverscrollClampTask == nil else { return }
        pendingOverscrollClampTask = Task { @MainActor in
            await Task.yield()
            pendingOverscrollClampTask = nil
            guard !Task.isCancelled,
                  scrollPhase == .idle,
                  scrollTracker.isOverscrolledPastBottom else { return }
            clampScrollAfterSettle(proxy, isScrollable: isScrollable)
        }
    }

    private func clampScrollAfterSettle(_ proxy: ScrollViewProxy, isScrollable: Bool) {
        if isScrollable {
            scrollToBottom(proxy, animated: false)
        } else if let firstID = ai.messages.first?.id {
            proxy.scrollTo(firstID, anchor: .top)
        }
    }

    private func scheduleAutoFollowScroll(
        _ proxy: ScrollViewProxy,
        immediate: Bool = false,
        animated: Bool = false
    ) {
        guard isAutoFollowEnabled,
              scrollPhase != .interacting,
              scrollPhase != .decelerating else { return }

        let elapsed = ContinuousClock.now - lastAutoScrollAt
        if immediate || elapsed >= .milliseconds(90) {
            pendingAutoScrollTask?.cancel()
            pendingAutoScrollTask = nil
            lastAutoScrollAt = .now
            scrollToBottom(proxy, animated: animated)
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
                scrollToBottom(proxy, animated: animated)
            }
        }
    }

    private func handleNavigate(_ route: AppRoute) {
        isInputFocused = false
        if let onNavigateRoute {
            // Root owns the modal close so it can record the return anchor before dismissing.
            onNavigateRoute(route)
        } else {
            onClose()
            if case .subject(let id) = route {
                model.openSubjectFromAnyTab(id)
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        if reduceMotion || !animated {
            proxy.scrollTo("ai-chat-bottom", anchor: .bottom)
        } else {
            withAnimation(.easeOut(duration: 0.16)) {
                proxy.scrollTo("ai-chat-bottom", anchor: .bottom)
            }
        }
    }

    // MARK: - Floating Single-Row Liquid Glass Capsule Composer

    private var floatingComposerBar: some View {
        let canSend = ai.isActiveProviderReady
            && (!inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || stagedAttachment != nil)
        let supportsThinking = ai.activeProfile.providerKind != .appleFoundation && ai.isActiveProviderReady

        return VStack(spacing: 8) {
            if let quoted = quotedReplyText, !quoted.isEmpty {
                SharedAIQuoteReplyBanner(previewText: quoted, scheme: scheme) {
                    quotedReplyText = nil
                }
            }

            if ai.isActiveProviderReady {
                SharedAIComposerSuggestionsBar(
                    model: model,
                    inputText: $inputText,
                    scheme: scheme,
                    reduceTransparency: reduceTransparency,
                    onRunSlashCommand: { handleSlashCommand($0) },
                    onSelectMentionSubject: { subject in
                        let ctx = model.aiPageContext(for: subject)
                        ai.activePageContext = ctx
                        onSelectPageContext?(ctx)
                    }
                )
            }

            if let thumb = stagedThumbnail, let att = stagedAttachment {
                HStack(spacing: 10) {
                    Button {
                        imagePreviewPayload = IOSAIImagePreviewPayload(
                            image: thumb,
                            caption: att.caption,
                            sourceID: "ai-staged-image"
                        )
                    } label: {
                        Image(uiImage: thumb)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 46, height: 46)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .iosAISheetZoomSource(id: "ai-staged-image", in: aiSheetZoom)
                    }
                    .buttonStyle(IOSAIPressableStyle(pressedScale: 0.94))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已选择图片")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("输入问题一起发送，或直接发送让\(activePersona.name)看图")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button {
                        withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                            stagedAttachment = nil
                            stagedThumbnail = nil
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(IOSAIPressableStyle(pressedScale: 0.90))
                    .accessibilityLabel("移除已选图片")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .iosDetailGlassSurface(
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous),
                    interactive: false,
                    reduceTransparency: reduceTransparency,
                    scheme: scheme
                )
                .transition(
                    reduceMotion
                        ? .opacity
                        : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom))
                )
            }

            HStack(alignment: .bottom, spacing: 4) {
                composerLeadingMenu

                TextField(
                    ai.isActiveProviderReady ? "发消息" : "请先配置模型 API Key",
                    text: $inputText,
                    axis: .vertical
                )
                .font(.body)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .padding(.vertical, 12)
                .focused($isInputFocused)
                .disabled(!ai.isActiveProviderReady)
                .accessibilityIdentifier("ios-ai-input-field")

                composerTrailingActions(canSend: canSend, supportsThinking: supportsThinking)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .frame(minHeight: 50)
            .iosDetailGlassSurface(
                in: RoundedRectangle(cornerRadius: 25, style: .continuous),
                interactive: false,
                reduceTransparency: reduceTransparency,
                scheme: scheme
            )
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.28 : 0.06),
                radius: 10,
                y: 3
            )
            .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: inputText.isEmpty)
        }
        .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: stagedThumbnail != nil)
        .padding(.horizontal, IOSMetrics.horizontalPadding)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(
            IOSAIEdgeBlurVeil(
                edge: .bottom,
                scheme: scheme,
                pureBlack: pureBlack,
                reduceTransparency: reduceTransparency
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    @ViewBuilder
    private var composerLeadingMenu: some View {
        if ai.isActiveProviderReady {
            Menu {
                Button {
                    isInputFocused = false
                    showContextPickerSheet = true
                } label: {
                    Label(
                        currentContext == nil ? "关联作品或厂牌…" : "切换关联上下文…",
                        systemImage: "link.badge.plus"
                    )
                }
                if currentContext != nil {
                    Button(role: .destructive) {
                        if let onClearPageContext {
                            onClearPageContext()
                        } else {
                            ai.clearPageContext()
                        }
                    } label: {
                        Label("解除当前关联", systemImage: "link.badge.minus")
                    }
                }

                Divider()

                Button {
                    isInputFocused = false
                    showPhotoPicker = true
                } label: {
                    Label("选择图片", systemImage: "photo")
                }

                Button {
                    pasteClipboardImage()
                } label: {
                    Label("粘贴剪贴板图片", systemImage: "doc.on.clipboard")
                }

                if ai.hasSubstantiveMessages {
                    Button {
                        _ = ai.startNewTopic(context: currentContext)
                    } label: {
                        Label("开启新话题", systemImage: "plus.bubble")
                    }
                    Button {
                        let md = ai.exportCurrentTopicMarkdown()
                        if !md.isEmpty {
                            UIPasteboard.general.string = md
                            model.showToast("已复制当前话题 Markdown")
                        }
                    } label: {
                        Label("复制本话题为 Markdown", systemImage: "doc.richtext")
                    }
                }

                Section("快捷玩法") {
                    creativePlayButtons
                }
            } label: {
                Group {
                    if isPreparingPhoto {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "plus")
                            .font(.system(size: 19, weight: .regular))
                    }
                }
                .foregroundStyle(stagedAttachment != nil ? IOSPalette.accent : Color.primary)
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("发送图片与快捷玩法")
            .accessibilityIdentifier("ios-ai-photo-picker-button")
        } else {
            Image(systemName: "plus")
                .font(.system(size: 19, weight: .regular))
                .foregroundStyle(.tertiary)
                .frame(width: 40, height: 44)
        }
    }

    private func composerTrailingActions(canSend: Bool, supportsThinking: Bool) -> some View {
        let isStreaming = ai.isStreaming
        let primaryFill: Color = {
            if isStreaming {
                return Color.primary
            }
            return canSend
                ? IOSAIChatStyle.scrollToBottomFill(scheme: scheme)
                : Color.primary.opacity(scheme == .dark ? 0.10 : 0.06)
        }()
        let primaryForeground: Color = {
            if isStreaming {
                return Color(uiColor: .systemBackground)
            }
            return canSend
                ? IOSAIChatStyle.userBubbleText(scheme: scheme)
                : Color.secondary.opacity(0.65)
        }()

        return HStack(spacing: 2) {
            if supportsThinking {
                Button {
                    withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                        ai.updateActiveProfile { $0.thinkingEnabled.toggle() }
                    }
                } label: {
                    Image(systemName: ai.activeProfile.thinkingEnabled ? "brain.head.profile.fill" : "brain.head.profile")
                        .font(.system(size: 15, weight: .medium))
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: ai.activeProfile.thinkingEnabled && !reduceMotion)
                        .foregroundStyle(
                            ai.activeProfile.thinkingEnabled
                                ? IOSPalette.accent
                                : Color.primary.opacity(0.45)
                        )
                        .frame(width: 34, height: 34)
                        .background(
                            Circle().fill(
                                ai.activeProfile.thinkingEnabled
                                    ? IOSPalette.accent.opacity(scheme == .dark ? 0.24 : 0.14)
                                    : Color.clear
                            )
                        )
                        .frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IOSAIPressableStyle(pressedScale: 0.88))
                .sensoryFeedback(.selection, trigger: ai.activeProfile.thinkingEnabled)
                .accessibilityLabel(ai.activeProfile.thinkingEnabled ? "关闭思考模式" : "开启思考模式")
                .accessibilityIdentifier("ios-ai-quick-thinking-toggle")
            }

            Button {
                if isStreaming {
                    ai.stopStreaming()
                } else {
                    let draft = inputText
                    let attachment = stagedAttachment
                    withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                        inputText = ""
                        stagedAttachment = nil
                        stagedThumbnail = nil
                    }
                    sendPrompt(draft, imageAttachment: attachment)
                }
            } label: {
                Image(systemName: isStreaming ? "stop.fill" : "arrow.up")
                    .font(isStreaming ? .caption.weight(.bold) : .subheadline.weight(.bold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(primaryForeground)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(primaryFill))
                    .scaleEffect((isStreaming || canSend || reduceMotion) ? 1.0 : 0.93)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IOSAIPressableStyle(pressedScale: 0.88))
            .disabled(!isStreaming && !canSend)
            .accessibilityLabel(isStreaming ? "停止生成" : "发送")
            .accessibilityIdentifier(isStreaming ? "ios-ai-stop-button" : "ios-ai-send-button")
        }
        .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: isStreaming)
        .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: canSend)
    }

    private func pasteClipboardImage() {
        guard let data = SharedAIClipboard.readClipboardImageData(),
              let uiImage = UIImage(data: data) else {
            model.showToast("剪贴板中暂无图片")
            return
        }
        isPreparingPhoto = true
        Task {
            defer { isPreparingPhoto = false }
            let profile = ai.activeProfile
            let willUseVision = profile.currentModelDescriptor.supportsVision || profile.providerKind == .deepseek
            if let attachment = await IOSPlayerFrameBridge.prepareAttachment(
                from: uiImage,
                caption: "剪贴板图片",
                needsOCRFallback: !willUseVision
            ) {
                withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                    stagedAttachment = attachment
                    stagedThumbnail = uiImage
                }
            } else {
                model.showToast("无法解析剪贴板图片")
            }
        }
    }

    private func sendPrompt(_ prompt: String, imageAttachment: AIImageAttachment? = nil) {
        guard ai.isActiveProviderReady else { return }
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || imageAttachment != nil else { return }
        if let exactCmd = SharedAISlashCommand(rawValue: trimmed), imageAttachment == nil {
            handleSlashCommand(exactCmd)
            return
        }
        sendHapticTrigger &+= 1
        isInputFocused = false
        isAutoFollowEnabled = true
        let quote = quotedReplyText
        quotedReplyText = nil
        var finalPrompt = trimmed.isEmpty && imageAttachment != nil
            ? "帮我看看这张图片里的内容"
            : trimmed
        if let quote, !quote.isEmpty {
            finalPrompt = "【引用回复：「\(quote)」】\n\(finalPrompt)"
        }
        ai.sendMessage(finalPrompt, pageContext: currentContext, imageAttachment: imageAttachment)
    }

    private func handleSlashCommand(_ cmd: SharedAISlashCommand) {
        inputText = ""
        switch cmd {
        case .recap:
            if let ctx = currentContext {
                sendPrompt("帮我无剧透梳理一下「\(ctx.badgeTitle)」目前的前情回顾与核心看点")
            } else {
                sendPrompt("帮我回顾一下我最近在追的几部番的进度和看点")
            }
        case .report:
            sendPrompt("帮我生成一份今年宅力报告，统计已看、在追与口味基因")
        case .recommend:
            sendPrompt("按我的追番口味画像，帮我推荐 3 部还没看过的高分番")
        case .sourceDoctor:
            if let ctx = currentContext {
                sendPrompt("帮我排查一下「\(ctx.badgeTitle)」的片源和可用订阅")
            } else {
                sendPrompt("帮我检查当前片源订阅状态并推荐可用的公开聚合订阅")
            }
        case .newTopic:
            _ = ai.startNewTopic(context: currentContext)
        case .clearContext:
            if let onClearPageContext {
                onClearPageContext()
            } else {
                ai.clearPageContext()
            }
        case .exportMarkdown:
            let md = ai.exportCurrentTopicMarkdown()
            if !md.isEmpty {
                UIPasteboard.general.string = md
                model.showToast("已复制当前话题 Markdown")
            } else {
                model.showToast("当前话题暂无可导出内容")
            }
        }
    }

    private func beginSubscriptionPreviewQueue(_ selected: [AISourceCandidateCardData]) {
        guard !selected.isEmpty else { return }
        subscriptionQueueTask?.cancel()
        subscriptionQueueTask = nil
        isInputFocused = false
        lastSubscriptionCommitted = false
        subscriptionPreviewQueue = Array(selected.dropFirst())
        activePreviewCandidate = selected.first
    }

    private func advanceSubscriptionPreviewQueue() {
        guard activePreviewCandidate == nil, !subscriptionPreviewQueue.isEmpty else { return }
        let next = subscriptionPreviewQueue.removeFirst()
        subscriptionQueueTask?.cancel()
        subscriptionQueueTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            subscriptionQueueTask = nil
            activePreviewCandidate = next
        }
    }

}

// MARK: - Isolated Streaming Auto-Follow Observer

/// Subscribes only to `activeStream.textUpdateTick` and `activeStream.activeToolStatus`
/// so high-frequency streaming deltas trigger throttled bottom follow without invalidating
/// the outer `IOSAIChatView` body or any historical message rows.
private struct IOSAIStreamAutoFollowObserver: View {
    let activeStream: AIActiveStreamState
    let onContentAdvanced: () -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: activeStream.textUpdateTick) { _, _ in
                onContentAdvanced()
            }
            .onChange(of: activeStream.activeToolStatus) { _, _ in
                onContentAdvanced()
            }
    }
}

// MARK: - Bubble Message Row

private struct IOSAIMessageRow: View {
    @Bindable var model: AppModel
    let message: AIMessageRecord
    /// Non-nil only for the single actively streaming assistant row, isolating all
    /// high-frequency token updates from historical rows and the parent chat view.
    let activeStream: AIActiveStreamState?
    let persona: AIPersona
    let showSpeakerHeader: Bool
    let fallbackActiveToolStatus: String?
    let scheme: ColorScheme
    let isCopied: Bool
    let isSearchHighlighted: Bool
    let animateEntrance: Bool
    var initiallyExpandedReasoning: Bool = false
    var zoomNamespace: Namespace.ID? = nil
    var zoomCoordinator: IOSZoomCoordinator? = nil
    let imageZoomNamespace: Namespace.ID
    let onCopy: () -> Void
    let onOpenImage: (AIImageAttachment, String) -> Void
    let onRetry: (() -> Void)?
    var onToggleStar: (() -> Void)? = nil
    var onQuote: (() -> Void)? = nil
    let onEdit: (() -> Void)?
    let onDelete: (() -> Void)?
    let onNavigate: (AppRoute) -> Void
    let onPlaySubject: (Subject) -> Void
    let onPreviewSubscriptions: ([AISourceCandidateCardData]) -> Void
    let onRetrySourceKeyword: (String, String) -> Void
    let onRequestSourceSearch: (String) -> Void
    let onApplyReviewDraft: (AIReviewDraftCardData) -> Void

    @State private var isReasoningExpanded: Bool
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    init(
        model: AppModel,
        message: AIMessageRecord,
        activeStream: AIActiveStreamState?,
        persona: AIPersona,
        showSpeakerHeader: Bool,
        fallbackActiveToolStatus: String?,
        scheme: ColorScheme,
        isCopied: Bool,
        isSearchHighlighted: Bool = false,
        animateEntrance: Bool,
        initiallyExpandedReasoning: Bool = false,
        zoomNamespace: Namespace.ID? = nil,
        zoomCoordinator: IOSZoomCoordinator? = nil,
        imageZoomNamespace: Namespace.ID,
        onCopy: @escaping () -> Void,
        onOpenImage: @escaping (AIImageAttachment, String) -> Void,
        onRetry: (() -> Void)?,
        onToggleStar: (() -> Void)? = nil,
        onQuote: (() -> Void)? = nil,
        onEdit: (() -> Void)? = nil,
        onDelete: (() -> Void)? = nil,
        onNavigate: @escaping (AppRoute) -> Void,
        onPlaySubject: @escaping (Subject) -> Void,
        onPreviewSubscriptions: @escaping ([AISourceCandidateCardData]) -> Void,
        onRetrySourceKeyword: @escaping (String, String) -> Void,
        onRequestSourceSearch: @escaping (String) -> Void,
        onApplyReviewDraft: @escaping (AIReviewDraftCardData) -> Void
    ) {
        self._model = Bindable(model)
        self.message = message
        self.activeStream = activeStream
        self.persona = persona
        self.showSpeakerHeader = showSpeakerHeader
        self.fallbackActiveToolStatus = fallbackActiveToolStatus
        self.scheme = scheme
        self.isCopied = isCopied
        self.isSearchHighlighted = isSearchHighlighted
        self.animateEntrance = animateEntrance
        self.initiallyExpandedReasoning = initiallyExpandedReasoning
        self.zoomNamespace = zoomNamespace
        self.zoomCoordinator = zoomCoordinator
        self.imageZoomNamespace = imageZoomNamespace
        self.onCopy = onCopy
        self.onOpenImage = onOpenImage
        self.onRetry = onRetry
        self.onToggleStar = onToggleStar
        self.onQuote = onQuote
        self.onEdit = onEdit
        self.onDelete = onDelete
        self.onNavigate = onNavigate
        self.onPlaySubject = onPlaySubject
        self.onPreviewSubscriptions = onPreviewSubscriptions
        self.onRetrySourceKeyword = onRetrySourceKeyword
        self.onRequestSourceSearch = onRequestSourceSearch
        self.onApplyReviewDraft = onApplyReviewDraft
        self._isReasoningExpanded = State(initialValue: initiallyExpandedReasoning)
    }

    private var isLiveStreamBound: Bool {
        message.state == .streaming && activeStream?.messageID == message.id
    }

    private var liveVisibleText: String {
        if isLiveStreamBound, let stream = activeStream {
            return stream.content
        }
        return message.visibleText
    }

    private var liveReasoningContent: String {
        if isLiveStreamBound, let stream = activeStream {
            return stream.reasoningContent
        }
        return message.reasoningContent ?? ""
    }

    private var liveActiveToolStatus: String? {
        guard message.state == .streaming else { return nil }
        if isLiveStreamBound, let stream = activeStream {
            return stream.activeToolStatus ?? fallbackActiveToolStatus
        }
        return fallbackActiveToolStatus
    }

    private var liveToolStatusNotes: [String] {
        if isLiveStreamBound, let stream = activeStream, !stream.toolStatusNotes.isEmpty {
            return stream.toolStatusNotes
        }
        return message.toolStatusNotes
    }

    private var liveToolTraces: [AIToolTraceRecord] {
        if isLiveStreamBound, let stream = activeStream, !stream.toolTraces.isEmpty {
            return stream.toolTraces
        }
        return message.toolTraces
    }

    private var hasWideMarkdownContent: Bool {
        let text = liveVisibleText
        return text.contains("\n|") || text.hasPrefix("|") || text.contains("```")
    }

    var body: some View {
        Group {
            if message.role == .user {
                userBubble
            } else {
                assistantBubbleBlock
            }
        }
        .iosAIMessageEntrance(isUser: message.role == .user, animateOnAppear: animateEntrance)
    }

    private var userBubble: some View {
        let imageSourceID = "ai-msg-img-\(message.id)"
        return HStack {
            Spacer(minLength: 52)
            VStack(alignment: .trailing, spacing: 6) {
                if let att = message.imageAttachment,
                   let img = IOSPlayerAttachmentImageCache.image(for: message.id, base64Data: att.base64Data) {
                    Button {
                        onOpenImage(att, imageSourceID)
                    } label: {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 180, height: 102)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(6)
                                    .background(Circle().fill(Color.black.opacity(0.45)))
                                    .padding(6)
                            }
                            .iosAISheetZoomSource(id: imageSourceID, in: imageZoomNamespace)
                    }
                    .buttonStyle(IOSAIPressableStyle(pressedScale: 0.96))
                    .accessibilityLabel("查看大图")
                    if let cap = att.caption?.trimmingCharacters(in: .whitespacesAndNewlines), !cap.isEmpty {
                        Label(cap, systemImage: "viewfinder")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Text(message.visibleText)
                    .font(.body)
                    .lineSpacing(3)
                    .foregroundStyle(IOSAIChatStyle.userBubbleText(scheme: scheme))
                    .textSelection(.enabled)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: 21, style: .continuous)
                            .fill(IOSAIChatStyle.userBubbleFill(scheme: scheme, reduceTransparency: reduceTransparency))
                            .overlay(
                                RoundedRectangle(cornerRadius: 21, style: .continuous)
                                    .strokeBorder(
                                        isSearchHighlighted
                                            ? IOSPalette.accent
                                            : (scheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.45)),
                                        lineWidth: isSearchHighlighted ? 1.8 : 0.5
                                    )
                            )
                    )
                    .contextMenu {
                        Button("复制", systemImage: "doc.on.doc", action: onCopy)
                        if let onEdit {
                            Button("编辑并重发", systemImage: "pencil", action: onEdit)
                        }
                        if let onDelete {
                            Button("删除", systemImage: "trash", role: .destructive, action: onDelete)
                        }
                    }
            }
        }
    }

    private var assistantBubbleBlock: some View {
        let visibleText = liveVisibleText
        let reasoning = liveReasoningContent
        let activeTool = liveActiveToolStatus
        let toolNotes = liveToolStatusNotes
        let toolTraces = liveToolTraces
        let isStreaming = (message.state == .streaming)
        let showProcessSection = !reasoning.isEmpty
            || !toolNotes.isEmpty
            || !toolTraces.isEmpty
            || activeTool != nil
            || (isStreaming && visibleText.isEmpty)
        let trailingBreathingRoom: CGFloat = hasWideMarkdownContent ? 10 : 34
        let shouldExpandBubbleWidth = isReasoningExpanded
            || (showProcessSection && !visibleText.isEmpty)
        let hasBubbleBody = showProcessSection || !visibleText.isEmpty

        return VStack(alignment: .leading, spacing: 8) {
            if showSpeakerHeader || message.state == .cancelled {
                HStack(spacing: 6) {
                    if showSpeakerHeader {
                        IOSAIAvatar(persona: persona, size: 22)
                        Text(persona.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    if message.state == .cancelled {
                        Text(showSpeakerHeader ? "· 已停止" : "已停止")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 4)
            }

            if hasBubbleBody {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 10) {
                        if showProcessSection {
                            SharedAIProcessSection(
                                reasoning: reasoning,
                                toolStatusNotes: toolNotes,
                                toolTraces: toolTraces,
                                activeToolStatus: activeTool,
                                isStreaming: isStreaming,
                                hasVisibleReply: !visibleText.isEmpty,
                                isExpanded: $isReasoningExpanded,
                                scheme: scheme,
                                reduceMotion: reduceMotion,
                                accessibilityID: "ios-ai-reasoning-toggle"
                            )
                        }

                        if showProcessSection && !visibleText.isEmpty {
                            Rectangle()
                                .fill(scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                                .frame(height: 0.5)
                        }

                        if !visibleText.isEmpty {
                            IOSAIMarkdownView(
                                text: visibleText,
                                scheme: scheme,
                                style: .editorial,
                                expandsToFullWidth: shouldExpandBubbleWidth
                            )
                        }
                    }
                    .frame(maxWidth: shouldExpandBubbleWidth ? .infinity : nil, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .background(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(IOSAIChatStyle.assistantBubbleFill(scheme: scheme, reduceTransparency: reduceTransparency))
                            .overlay(
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .strokeBorder(
                                        isSearchHighlighted
                                            ? IOSPalette.accent
                                            : IOSAIChatStyle.assistantBubbleBorder(scheme: scheme, reduceTransparency: reduceTransparency),
                                        lineWidth: isSearchHighlighted ? 1.8 : 0.6
                                    )
                            )
                    )
                    .contextMenu {
                        if !visibleText.isEmpty {
                            Button("复制", systemImage: "doc.on.doc", action: onCopy)
                        }
                        if let onQuote, !visibleText.isEmpty {
                            Button("引用回复", systemImage: "quote.bubble", action: onQuote)
                        }
                        if let onToggleStar {
                            Button(
                                message.isStarred ? "取消星标收藏" : "星标收藏",
                                systemImage: message.isStarred ? "star.slash" : "star",
                                action: onToggleStar
                            )
                        }
                        if let onRetry {
                            Button("重新生成", systemImage: "arrow.clockwise", action: onRetry)
                        }
                        if let onDelete {
                            Button("删除", systemImage: "trash", role: .destructive, action: onDelete)
                        }
                    }

                    Spacer(minLength: trailingBreathingRoom)
                }
            }

            if !message.richCards.isEmpty && message.state != .streaming {
                IOSAIRichCardsRail(
                    model: model,
                    cards: message.richCards,
                    scheme: scheme,
                    messageID: message.id,
                    zoomNamespace: zoomNamespace,
                    zoomCoordinator: zoomCoordinator,
                    onNavigate: onNavigate,
                    onPlaySubject: onPlaySubject,
                    onPreviewSubscriptions: onPreviewSubscriptions,
                    onRetrySourceKeyword: onRetrySourceKeyword,
                    onRequestSourceSearch: onRequestSourceSearch,
                    onApplyReviewDraft: onApplyReviewDraft
                )
                .padding(.trailing, 8)
                .iosAIRichCardsEntrance(animateOnAppear: animateEntrance)
            }

            if case .failed(let errorText) = message.state {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.red.opacity(scheme == .dark ? 0.18 : 0.09))
                )
                .padding(.trailing, 34)
            }

            if message.state != .streaming && (!message.content.isEmpty || onRetry != nil) {
                HStack(spacing: 0) {
                    if !message.content.isEmpty {
                        Button(action: onCopy) {
                            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                .font(.caption.weight(.medium))
                                .contentTransition(.symbolEffect(.replace))
                                .foregroundStyle(isCopied ? IOSPalette.accent : Color.secondary.opacity(onRetry != nil ? 0.72 : 0.48))
                                .frame(width: 36, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IOSAIPressableStyle(pressedScale: 0.88))
                        .sensoryFeedback(.success, trigger: isCopied)
                        .accessibilityLabel(isCopied ? "已复制" : "复制")
                    }

                    if let onRetry {
                        Button(action: onRetry) {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.tertiary)
                                .frame(width: 36, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IOSAIPressableStyle(pressedScale: 0.88))
                        .accessibilityLabel("重新生成")
                        .accessibilityIdentifier("ios-ai-retry-button")
                    }

                    if message.isStarred {
                        Button {
                            onToggleStar?()
                        } label: {
                            Image(systemName: "star.fill")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.yellow)
                                .frame(width: 32, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IOSAIPressableStyle(pressedScale: 0.88))
                        .accessibilityLabel("已星标收藏，点按取消")
                        .accessibilityIdentifier("ios-ai-starred-indicator")
                    }
                }
                .padding(.leading, 4)
                .padding(.top, -2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Inline Timeline Search & Timestamp Formatting

enum IOSAIChatTimestamp {
    static func compact(
        for date: Date,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> String {
        let elapsed = now.timeIntervalSince(date)
        if calendar.isDate(date, inSameDayAs: now) {
            if elapsed < 60 && elapsed >= 0 {
                return "刚刚"
            }
            if elapsed < 3600 && elapsed >= 0 {
                return "\(max(1, Int(elapsed / 60))) 分钟前"
            }
            return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        }
        let startOfToday = calendar.startOfDay(for: now)
        let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
        if calendar.isDate(date, inSameDayAs: startOfYesterday) {
            return "昨天 " + date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits))
        }
        return date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits))
    }
}

/// Lightweight inline frosted search bar & results overlay anchored directly beneath
/// the top-leading search button on the unified main timeline.
///
/// Owns its own `query` and focus state so typing/filtering never invalidates the parent
/// `IOSAIChatView` body or reflows the message stream, and uses an opaque-tinted frosted
/// surface rather than stacking a third dynamic `.regularMaterial` blur over `IOSAIGlassStage`.
struct IOSAIChatInlineSearchPanel: View {
    @Bindable var ai: AICompanionModel
    var initialQuery: String = ""
    var autoFocus: Bool = true
    let onSelectResult: (AIMessageRecord) -> Void
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    @State private var query: String
    @FocusState private var isFocused: Bool

    init(
        ai: AICompanionModel,
        initialQuery: String = "",
        autoFocus: Bool = true,
        onSelectResult: @escaping (AIMessageRecord) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self._ai = Bindable(ai)
        self.initialQuery = initialQuery
        self.autoFocus = autoFocus
        self.onSelectResult = onSelectResult
        self.onDismiss = onDismiss
        self._query = State(initialValue: initialQuery)
    }

    @State private var onlyStarred = false

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var results: [AIMessageRecord] {
        if onlyStarred {
            let starred = ai.starredMessages.reversed()
            if trimmedQuery.isEmpty { return Array(starred) }
            return starred.filter { $0.visibleText.localizedCaseInsensitiveContains(trimmedQuery) }
        }
        return ai.searchMessages(query: trimmedQuery)
    }

    var body: some View {
        let panelShape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)

                    TextField("搜索聊天记录、番剧或角色", text: $query)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .focused($isFocused)
                        .submitLabel(.search)
                        .autocorrectionDisabled(true)
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("ios-ai-timeline-search-field")

                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.footnote)
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除搜索")
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(
                    Capsule(style: .continuous)
                        .fill(
                            reduceTransparency
                                ? IOSPalette.surface(for: scheme)
                                : (scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.055))
                        )
                )

                Button("取消") {
                    isFocused = false
                    onDismiss()
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .accessibilityIdentifier("ios-ai-search-cancel-button")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            HStack(spacing: 8) {
                Button {
                    onlyStarred.toggle()
                } label: {
                    Label(
                        onlyStarred ? "仅看星标（\(ai.starredMessages.count)）" : "星标收藏（\(ai.starredMessages.count)）",
                        systemImage: onlyStarred ? "star.fill" : "star"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(onlyStarred ? IOSPalette.accent : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        onlyStarred
                            ? IOSPalette.accent.opacity(scheme == .dark ? 0.22 : 0.12)
                            : Color.primary.opacity(scheme == .dark ? 0.08 : 0.05),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            if !trimmedQuery.isEmpty || onlyStarred {
                IOSAIPanelDivider(leadingInset: 12)

                if results.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                        Text("没有找到“\(trimmedQuery)”相关记录")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .padding(.horizontal, 16)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("找到 \(results.count) 条记录")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .monospacedDigit()
                            .padding(.horizontal, 14)
                            .padding(.top, 8)
                            .padding(.bottom, 4)

                        let cappedResults = Array(results.prefix(30))
                        if cappedResults.count <= 3 {
                            VStack(spacing: 0) {
                                ForEach(Array(cappedResults.enumerated()), id: \.element.id) { index, hit in
                                    if index > 0 {
                                        IOSAIPanelDivider(leadingInset: 44)
                                    }
                                    searchResultRow(hit)
                                }
                            }
                        } else {
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    ForEach(Array(cappedResults.enumerated()), id: \.element.id) { index, hit in
                                        if index > 0 {
                                            IOSAIPanelDivider(leadingInset: 44)
                                        }
                                        searchResultRow(hit)
                                    }
                                }
                            }
                            .frame(height: 248)
                            .scrollIndicators(.hidden)
                        }
                    }
                    .padding(.bottom, 6)
                }
            }
        }
        .background {
            panelShape.fill(
                reduceTransparency
                    ? IOSPalette.surface(for: scheme)
                    : (scheme == .dark ? Color(white: 0.14) : Color(white: 0.99))
            )
        }
        .overlay(
            panelShape.strokeBorder(
                reduceTransparency
                    ? IOSPalette.hairline(for: scheme)
                    : (scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.07)),
                lineWidth: 0.65
            )
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0.34 : 0.10), radius: 12, y: 5)
        .onAppear {
            if autoFocus {
                isFocused = true
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ios-ai-search-panel")
    }

    private func searchResultRow(_ hit: AIMessageRecord) -> some View {
        let isUser = hit.role == .user
        let speaker = isUser ? "我" : ai.persona(for: hit.personaID).name
        let timeText = IOSAIChatTimestamp.compact(for: hit.createdAt)
        let preview = hit.visibleText
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return Button {
            onSelectResult(hit)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                if isUser {
                    ZStack {
                        Circle()
                            .fill(IOSPalette.accent.opacity(scheme == .dark ? 0.24 : 0.16))
                        Image(systemName: "person.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(IOSPalette.accent)
                    }
                    .frame(width: 22, height: 22)
                    .padding(.top, 1)
                } else {
                    IOSAIAvatar(persona: ai.persona(for: hit.personaID), size: 22)
                        .padding(.top, 1)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(preview.isEmpty ? "（含卡片或图片内容）" : preview)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 5) {
                        Text(speaker)
                            .lineLimit(1)
                        if hit.isPlayerMessage == true, let ep = hit.contextEpisodeLabel {
                            Text("·")
                            Label("陪看 \(ep)", systemImage: "play.rectangle.fill")
                                .lineLimit(1)
                        }
                        Text("·")
                        Text(timeText)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(IOSAIPressableStyle(pressedScale: 0.985, pressedOpacity: 0.85))
        .accessibilityIdentifier("ios-ai-search-hit-\(hit.id)")
    }
}

// MARK: - Searchable Model Picker Sheet (for providers with > 8 models)

struct IOSAIModelPickerSheet: View {
    @Bindable var ai: AICompanionModel
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    @State private var searchQuery = ""

    private var allModels: [AIModelDescriptor] {
        ai.activeProfile.effectiveModels
    }

    private var filteredModels: [AIModelDescriptor] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return allModels }
        return allModels.filter { item in
            item.displayName.localizedCaseInsensitiveContains(q)
                || item.id.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            searchBar

            if filteredModels.isEmpty {
                emptySearchState
            } else {
                modelList
            }
        }
        .background(
            IOSAIGlassStage(
                scheme: scheme,
                pureBlack: pureBlack,
                reduceTransparency: reduceTransparency
            )
        )
        .tint(Color.primary)
        .accessibilityIdentifier("ios-ai-model-picker-sheet")
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IOSAIPressableStyle(pressedScale: 0.90))
            .iosDetailGlassSurface(
                in: Circle(),
                interactive: true,
                reduceTransparency: reduceTransparency,
                scheme: scheme
            )
            .accessibilityLabel("关闭")

            VStack(alignment: .leading, spacing: 2) {
                Text("选择模型")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.primary)
                Text("\(ai.activeProfile.providerKind.displayName) · \(allModels.count) 个可用")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            if ai.activeProfile.providerKind.supportsModelDiscovery {
                Button {
                    Task { await ai.refreshModelsForActiveProfile() }
                } label: {
                    Group {
                        if ai.isRefreshingModels {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(IOSAIPressableStyle(pressedScale: 0.90))
                .disabled(ai.isRefreshingModels)
                .iosDetailGlassSurface(
                    in: Circle(),
                    interactive: true,
                    reduceTransparency: reduceTransparency,
                    scheme: scheme
                )
                .accessibilityLabel("刷新模型列表")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)

            TextField("搜索模型名称或 ID", text: $searchQuery)
                .font(.callout)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("ios-ai-model-search-field")

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .iosDetailGlassSurface(
            in: Capsule(),
            interactive: false,
            reduceTransparency: reduceTransparency,
            scheme: scheme
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var modelList: some View {
        List {
            ForEach(Array(filteredModels.enumerated()), id: \.element.id) { index, descriptor in
                let isSelected = descriptor.id == ai.activeProfile.modelID
                VStack(spacing: 0) {
                    modelRow(descriptor)
                    if index < filteredModels.count - 1 {
                        IOSAIPanelDivider(leadingInset: 16)
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(
                    IOSAICardTone.rowBackground(
                        isHighlighted: isSelected,
                        scheme: scheme,
                        reduceTransparency: reduceTransparency
                    )
                )
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.insetGrouped)
        .listRowSpacing(0)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
    }

    private func modelRow(_ descriptor: AIModelDescriptor) -> some View {
        let isSelected = descriptor.id == ai.activeProfile.modelID
        let provider = ai.activeProfile.providerKind.displayName
        let title = descriptor.displayName.hasPrefix(provider + " ")
            ? String(descriptor.displayName.dropFirst(provider.count + 1))
            : descriptor.displayName
        let capabilities = [
            descriptor.supportsThinking ? "思考" : nil,
            descriptor.supportsVision ? "看图" : nil,
            descriptor.supportsNativeWebSearch ? "联网" : nil
        ].compactMap { $0 }

        return Button {
            ai.updateActiveProfile { $0.modelID = descriptor.id }
            onDismiss()
        } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.callout.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        if descriptor.id != title {
                            Text(descriptor.id)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if !capabilities.isEmpty {
                            Text(capabilities.joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(IOSPalette.accent.opacity(0.9))
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 8)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(IOSPalette.accent)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var emptySearchState: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.title2)
                .foregroundStyle(.tertiary)
            Text("没有匹配的模型")
                .font(.headline)
                .foregroundStyle(.primary)
            Text("试试搜索其他关键词，或点击右上角刷新模型列表。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
        .padding(.bottom, 40)
    }
}

// MARK: - Edit & Resend Sheet

private struct IOSAIEditMessageSheet: View {
    let message: AIMessageRecord
    let scheme: ColorScheme
    let onCancel: () -> Void
    let onSubmit: (String) -> Void

    @State private var draft: String

    init(
        message: AIMessageRecord,
        scheme: ColorScheme,
        onCancel: @escaping () -> Void,
        onSubmit: @escaping (String) -> Void
    ) {
        self.message = message
        self.scheme = scheme
        self.onCancel = onCancel
        self.onSubmit = onSubmit
        _draft = State(initialValue: message.visibleText)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextEditor(text: $draft)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 120)
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(IOSPalette.surface(for: scheme))
                    )
                Text("重发后会重新生成这条消息之后的回复。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(16)
            .navigationTitle("编辑并重发")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("发送") {
                        onSubmit(draft)
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && message.imageAttachment == nil)
                }
            }
        }
    }
}

// MARK: - Empty State Greeting

/// Picks one random greeting on creation and re-rolls only when the persona
/// changes, so ordinary body updates never flicker the headline.
private struct IOSAIEmptyStateGreeting: View {
    let persona: AIPersona
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var greeting: String

    init(persona: AIPersona) {
        self.persona = persona
        _greeting = State(initialValue: IOSAIEmptyGreetings.random(for: persona))
    }

    var body: some View {
        Text(greeting)
            .font(.title3.weight(.bold))
            .multilineTextAlignment(.center)
            .id(greeting)
            .transition(
                reduceMotion
                    ? .opacity
                    : .opacity.combined(with: .scale(scale: 0.97))
            )
            .animation(IOSAIMotion.animation(.smooth, reduceMotion: reduceMotion), value: greeting)
            .accessibilityIdentifier("ios-ai-empty-greeting")
            .onChange(of: persona.id) { _, _ in
                greeting = IOSAIEmptyGreetings.random(for: persona)
            }
            .onChange(of: persona.name) { _, _ in
                greeting = IOSAIEmptyGreetings.random(for: persona)
            }
    }
}
#endif
