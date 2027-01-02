#if os(macOS)
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

private struct MacAIImagePreviewPayload: Identifiable {
    let id = UUID()
    let image: NSImage
    let caption: String?
}

/// Full-featured macOS AI companion chat view supporting BOTH:
/// 1. Full main-window sidebar destination (centered 820pt comfortable editorial column)
/// 2. Contextual trailing drawer (`isContextDrawer = true`, 396pt wide) opened from Subject/Studio/Broadcast
///
/// Mirrors iOS `IOSAIChatView` 1:1 (unified timeline, inline `⌘F` timeline search with pulse highlight,
/// soft topic dividers + undo, 66ms hot-channel streaming + persistent collapsible process section,
/// full GFM Markdown, all 9 rich card types, Tea Party dual-persona, Bangumi character contracts,
/// subscription multi-select preview, review draft prefill) plus desktop upgrades:
/// `Enter` send / `Shift+Enter` newline, `⌘V` clipboard image paste, drag-and-drop image upload,
/// and native `NSOpenPanel` / `.fileImporter`.
struct MacAIChatView: View {
    @Bindable var model: AppModel
    var initialPageContext: AIPageContext? = nil
    var isContextDrawer: Bool = false
    var onClose: (() -> Void)? = nil
    var onExpandFullScreen: (() -> Void)? = nil
    var onNavigateRoute: (AppRoute) -> Void
    var onClearPageContext: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dokiMacTabActive) private var isTabActive

    @State private var inputText = ""
    @State private var showSearchOverlay = false
    @State private var searchQuery = ""
    @State private var pendingScrollTargetMessageID: String?
    @State private var highlightedMessageID: String?
    @State private var highlightClearTask: Task<Void, Never>?

    @State private var showPersonaSheet = false
    @State private var showContextPickerSheet = false
    @State private var showModelPickerSheet = false
    @State private var showFileImporter = false
    @State private var isDropTargeted = false
    @State private var didApplyInitialContext = false

    @State private var stagedAttachment: AIImageAttachment?
    @State private var stagedThumbnail: NSImage?
    @State private var imagePreviewPayload: MacAIImagePreviewPayload?

    @State private var subscriptionPreviewQueue: [AISourceCandidateCardData] = []
    @State private var activePreviewCandidate: AISourceCandidateCardData?
    @State private var lastSubscriptionCommitted = false
    @State private var pendingReviewDraft: AIReviewDraftCardData?

    @State private var isAutoFollowEnabled = true
    @State private var isNearBottom = true
    @State private var isAwayFromBottom = false
    @State private var scrollPhase: ScrollPhase = .idle
    @State private var scrollToBottomTrigger = 0
    @State private var expandedMessageLimit: Int?
    @State private var greetingSeed = Int.random(in: 0..<100)
    @State private var copiedMessageID: String?
    @State private var editingMessage: AIMessageRecord?
    @State private var quotedReplyText: String?
    @State private var hoveredUserMessageID: String?
    @State private var isStreamReady = false
    @State private var streamHydrationTask: Task<Void, Never>?

    private var visibleMessageLimit: Int {
        expandedMessageLimit ?? (isContextDrawer ? 20 : 60)
    }

    @FocusState private var isInputFocused: Bool
    @FocusState private var isSearchFocused: Bool

    private var ai: AICompanionModel { model.ai }
    private var activePersona: AIPersona { ai.activePersona }
    private var currentContext: AIPageContext? { ai.activePageContext }

    private var isMultiPersonaConversation: Bool {
        if ai.teaPartySecondPersonaID != nil { return true }
        let distinct = Set(
            ai.messages
                .filter { $0.role == .assistant }
                .compactMap(\.personaID)
                .filter { !$0.isEmpty }
        )
        return distinct.count > 1
    }

    private var defaultStarterPrompts: [MacAIStarterPromptItem] {
        let accent = MacDesignTokens.accent(for: scheme)
        if let ctx = currentContext {
            let prompts = ctx.quickPrompts(allowingProgress: ai.allowProgressContext)
            if !prompts.isEmpty {
                let styles: [(icon: String, tint: Color)] = [
                    ("sparkles", accent),
                    ("map", Color(dokiHex: "4D82F7")),
                    ("person.2.wave.2", Color(dokiHex: "8B7CFF")),
                    ("square.and.pencil", MacDesignTokens.rating(for: scheme))
                ]
                return Array(prompts.prefix(4).enumerated()).map { idx, text in
                    let style = styles[idx % styles.count]
                    return MacAIStarterPromptItem(
                        id: "ctx-\(idx)-\(text)",
                        icon: style.icon,
                        tint: style.tint,
                        title: text,
                        subtitle: nil,
                        prompt: text
                    )
                }
            }
        }
        return [
            MacAIStarterPromptItem(
                id: "tonight",
                icon: "sparkles.tv.fill",
                tint: accent,
                title: "今晚有什么更新？",
                subtitle: "查看今日放送与在追新番排期",
                prompt: "帮我查一下今天有哪些动画放送更新，有没有我在追的？"
            ),
            MacAIStarterPromptItem(
                id: "sources",
                icon: "globe",
                tint: Color(dokiHex: "3B82F6"),
                title: "帮我找在线片源",
                subtitle: "联网寻找公开聚合订阅并实测校验",
                prompt: "帮我联网找几个能看新番的公开聚合订阅链接，先在本地实测校验再发我"
            ),
            MacAIStarterPromptItem(
                id: "studio",
                icon: "magnifyingglass",
                tint: Color(dokiHex: "7C6BF2"),
                title: "站内查番与厂牌",
                subtitle: "探索高分动画、声优与制作厂牌",
                prompt: "帮我查一下京阿尼的代表作，推荐几部高分作品"
            ),
            MacAIStarterPromptItem(
                id: "watchlist",
                icon: "brain.head.profile",
                tint: MacDesignTokens.rating(for: scheme),
                title: "我的追番清单",
                subtitle: "回顾在看进度与个性挑番建议",
                prompt: "看看我目前「在看」清单里有哪些番，给我聊聊看番建议"
            )
        ]
    }

    private var contentMaxWidth: CGFloat {
        isContextDrawer ? .infinity : 760
    }

    private var topScrollInset: CGFloat {
        let headerHeight: CGFloat = isContextDrawer ? 80 : 92
        let contextHeight: CGFloat = currentContext != nil ? 62 : 0
        return headerHeight + contextHeight
    }

    private var bottomScrollInset: CGFloat {
        let base: CGFloat = isContextDrawer ? 92 : 108
        return stagedThumbnail != nil ? base + 56 : base
    }

    var body: some View {
        ZStack(alignment: .top) {
            stageBackground

            ZStack(alignment: .bottomTrailing) {
                Group {
                    if !ai.isActiveProviderReady {
                        unconfiguredEmptyState
                    } else if !ai.hasSubstantiveMessages {
                        readyEmptyState
                    } else if isStreamReady || !isContextDrawer {
                        messageList
                            .transition(reduceMotion ? .identity : .opacity)
                    } else {
                        Color.clear
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if isAwayFromBottom && ai.hasSubstantiveMessages {
                    scrollToBottomButton
                        .padding(.trailing, isContextDrawer ? 16 : 28)
                        .padding(.bottom, bottomScrollInset + 6)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }

            floatingTopChrome
                .zIndex(10)

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                floatingBottomComposer
            }
            .zIndex(10)

            if showSearchOverlay {
                inlineSearchOverlay
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(20)
            }

            if isDropTargeted {
                dropOverlay
                    .zIndex(30)
            }
        }
        .onDrop(of: [.image, .fileURL], isTargeted: $isDropTargeted) { providers in
            handleImageDrop(providers)
        }
        .onPasteCommand(of: [.image, .fileURL]) { providers in
            if !handleImageDrop(providers) {
                pasteClipboardImage()
            }
        }
        .scrollEdgeEffectHidden(true, for: .top)
        .modifier(
            MacAIMainChatToolbarModifier(
                enabled: !isContextDrawer && isTabActive,
                hasSubstantiveMessages: ai.hasSubstantiveMessages,
                onSearch: toggleSearchOverlay,
                onNewTopic: { _ = ai.startNewTopic(context: nil) },
                onPersonas: { showPersonaSheet = true },
                onSettings: {
                    MacSettingsRouter.shared.select(.ai)
                    openSettings()
                }
            )
        )
        .onAppear {
            if !didApplyInitialContext {
                didApplyInitialContext = true
                if let initialPageContext, ai.activePageContext != initialPageContext {
                    ai.stagePageContext(initialPageContext)
                }
            }
            if !isContextDrawer {
                ai.restoreActiveConversationContextIfNeeded()
                isStreamReady = true
            } else if !ai.hasSubstantiveMessages || reduceMotion || MacMotion.isAutomatedCapture {
                isStreamReady = true
            } else if !isStreamReady {
                streamHydrationTask?.cancel()
                streamHydrationTask = Task { @MainActor in
                    // Defer heavy Markdown / rich-card tree construction until
                    // the leading portion of the `.inspector` slide animation completes.
                    try? await Task.sleep(for: .milliseconds(180))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.16)) {
                        isStreamReady = true
                    }
                }
            }
        }
        .onDisappear {
            streamHydrationTask?.cancel()
            streamHydrationTask = nil
        }
        .onChange(of: initialPageContext) { _, newCtx in
            if let newCtx {
                ai.stagePageContext(newCtx)
            }
        }
        .sheet(isPresented: $showPersonaSheet) {
            MacAIPersonaSheet(model: model) { showPersonaSheet = false }
        }
        .sheet(isPresented: $showContextPickerSheet) {
            MacAIContextPickerSheet(
                model: model,
                currentContext: currentContext,
                onSelect: { context in
                    ai.stagePageContext(context)
                    showContextPickerSheet = false
                },
                onClear: {
                    ai.clearPageContext()
                    onClearPageContext?()
                    showContextPickerSheet = false
                },
                onDismiss: { showContextPickerSheet = false }
            )
        }
        .sheet(isPresented: $showModelPickerSheet) {
            MacAIModelPickerSheet(ai: ai) { showModelPickerSheet = false }
        }
        .sheet(item: $imagePreviewPayload) { payload in
            MacAIImageLightboxSheet(image: payload.image, caption: payload.caption) {
                imagePreviewPayload = nil
            }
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
            } else {
                VStack(spacing: 12) {
                    Text("未能定位到该番剧，已取消回填。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("关闭") { pendingReviewDraft = nil }
                }
                .padding(24)
            }
        }
        .sheet(item: $editingMessage) { msg in
            MacAIEditMessageSheet(
                message: msg,
                accent: MacDesignTokens.accent(for: scheme),
                onCancel: {
                    editingMessage = nil
                },
                onSubmit: { updatedText in
                    let targetID = msg.id
                    editingMessage = nil
                    isAutoFollowEnabled = true
                    _ = ai.editAndResendMessage(targetID, newText: updatedText)
                }
            )
            .id(msg.id)
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: false
        ) { result in
            handleImageImport(result)
        }
        .background {
            // Only bind ⌘F in full-screen sidebar chat so context drawers never hijack
            // the main window's `.searchable` field.
            if !isContextDrawer {
                Button("") {
                    toggleSearchOverlay()
                }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(isContextDrawer ? "mac-ai-context-drawer" : "mac-ai-chat-root")
        .modifier(MacAIChatClippingModifier(isContextDrawer: isContextDrawer))
    }

    // MARK: - Stage Background

    @ViewBuilder
    private var stageBackground: some View {
        MacAIStageBackdrop(
            scheme: scheme,
            pureBlack: pureBlack,
            reduceTransparency: reduceTransparency,
            isCompact: isContextDrawer
        )
        .opacity(isContextDrawer && !reduceTransparency ? (scheme == .dark ? 0.86 : 0.84) : 1.0)
    }

    // MARK: - Muse-Style Floating Top Chrome (Center Avatar Pill + Edge Blur Veil)

    private var floatingTopChrome: some View {
        let profile = ai.activeProfile
        let models = profile.effectiveModels
        let teaPartner = ai.teaPartySecondPersonaID.flatMap { id in
            ai.personas.first(where: { $0.id == id && $0.id != activePersona.id })
        }

        return VStack(spacing: 0) {
            ZStack(alignment: .top) {
                if isContextDrawer {
                    HStack(alignment: .center) {
                        MacAIFloatingGlassPill {
                            MacAIHoverCircleMenu(
                                systemImage: "ellipsis",
                                iconSize: 13.5,
                                iconWeight: .semibold,
                                diameter: 26,
                                helpText: "更多操作",
                                accessibilityIdentifier: "mac-ai-drawer-more"
                            ) {
                                if ai.hasSubstantiveMessages {
                                    Button {
                                        toggleSearchOverlay()
                                    } label: {
                                        Label("搜索对话记录 (⌘F)", systemImage: "magnifyingglass")
                                    }
                                    Button {
                                        _ = ai.startNewTopic(context: currentContext)
                                    } label: {
                                        Label("开启新话题", systemImage: "plus.bubble")
                                    }
                                    Divider()
                                }
                                Button {
                                    showContextPickerSheet = true
                                } label: {
                                    Label(
                                        currentContext == nil ? "关联作品或厂牌…" : "切换关联上下文…",
                                        systemImage: "link.badge.plus"
                                    )
                                }
                                Menu {
                                    creativePlayButtons
                                } label: {
                                    Label("快捷玩法", systemImage: "sparkles")
                                }
                                Button {
                                    showPersonaSheet = true
                                } label: {
                                    Label("角色契约与茶话会…", systemImage: "person.crop.circle.badge.plus")
                                }
                                Button {
                                    MacSettingsRouter.shared.select(.ai)
                                    openSettings()
                                } label: {
                                    Label("看板娘设置…", systemImage: "gearshape")
                                }
                            }
                        }

                        Spacer(minLength: 0)

                        MacAIFloatingGlassPill {
                            if let onExpandFullScreen {
                                MacAIHoverCircleButton(
                                    systemImage: "arrow.up.left.and.arrow.down.right",
                                    iconSize: 11.5,
                                    iconWeight: .semibold,
                                    diameter: 26,
                                    helpText: "在主视图展开看板娘",
                                    accessibilityIdentifier: "mac-ai-drawer-expand",
                                    action: onExpandFullScreen
                                )
                            }
                            if let onClose {
                                MacAIHoverCircleButton(
                                    systemImage: "xmark",
                                    iconSize: 11,
                                    iconWeight: .bold,
                                    diameter: 26,
                                    helpText: "关闭抽屉 (Esc)",
                                    accessibilityIdentifier: "mac-ai-drawer-close",
                                    action: {
                                        if let textInput = NSApp.keyWindow?.firstResponder as? any NSTextInputClient,
                                           textInput.hasMarkedText() {
                                            return
                                        }
                                        onClose()
                                    }
                                )
                                .modifier(MacAIConditionalEscapeShortcut(enabled: !showSearchOverlay))
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 14)
                }

                MacAIMuseAvatarMenu(
                    persona: activePersona,
                    teaPartner: teaPartner,
                    isStreaming: ai.isStreaming,
                    isCompact: isContextDrawer,
                    showsWarningDot: !ai.isActiveProviderReady,
                    accessibilityIdentifier: "mac-ai-persona-menu"
                ) {
                    personaMenuSections
                    Divider()
                    modelMenuSections(profile: profile, models: models)
                }
                .padding(.top, isContextDrawer ? 12 : 14)
            }

            if let ctx = currentContext {
                contextBanner(ctx)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 10)
        .background(alignment: .top) {
            MacAIEdgeBlurVeil(
                edge: .top,
                scheme: scheme,
                pureBlack: pureBlack,
                reduceTransparency: reduceTransparency
            )
            .ignoresSafeArea(edges: .top)
        }
    }

    @ViewBuilder
    private var personaMenuSections: some View {
        Section("切换看板娘") {
            ForEach(ai.personas) { persona in
                Button {
                    ai.selectPersona(persona.id)
                    if ai.teaPartySecondPersonaID == persona.id {
                        ai.teaPartySecondPersonaID = nil
                    }
                } label: {
                    if persona.id == activePersona.id {
                        Label(persona.name, systemImage: "checkmark")
                    } else {
                        Text(persona.name)
                    }
                }
            }
        }

        let partners = ai.personas.filter { $0.id != activePersona.id }
        if !partners.isEmpty {
            Section("双人茶话会搭档") {
                Button {
                    ai.teaPartySecondPersonaID = nil
                } label: {
                    Label("单人对话", systemImage: ai.teaPartySecondPersonaID == nil ? "checkmark" : "person")
                }
                ForEach(partners) { partner in
                    Button {
                        ai.teaPartySecondPersonaID = partner.id
                    } label: {
                        Label(
                            partner.name,
                            systemImage: ai.teaPartySecondPersonaID == partner.id ? "checkmark" : "person.2"
                        )
                    }
                }
            }
        }

        Divider()

        Button {
            showPersonaSheet = true
        } label: {
            Label("角色契约与茶话会管理…", systemImage: "person.badge.plus")
        }
    }

    @ViewBuilder
    private func modelMenuSections(profile: AIProviderProfile, models: [AIModelDescriptor]) -> some View {
        Section("当前供应商：\(profile.providerKind.displayName)") {
            if models.count <= 8 {
                ForEach(models) { item in
                    Button {
                        ai.updateActiveProfile { $0.modelID = item.id }
                    } label: {
                        if item.id == profile.modelID {
                            Label(item.displayName, systemImage: "checkmark")
                        } else {
                            Text(item.displayName)
                        }
                    }
                }
            } else {
                Button {
                    showModelPickerSheet = true
                } label: {
                    Label("搜索全部 \(models.count) 个模型…", systemImage: "magnifyingglass")
                }
            }
        }

        if profile.providerKind != .appleFoundation {
            Toggle("深度思考", isOn: Binding(
                get: { profile.thinkingEnabled },
                set: { enabled in ai.updateActiveProfile { $0.thinkingEnabled = enabled } }
            ))
        }

        Divider()

        Menu("切换供应商") {
            ForEach(AIProviderKind.allCases) { kind in
                Button {
                    ai.selectProvider(kind)
                } label: {
                    if kind == profile.providerKind {
                        Label(kind.displayName, systemImage: "checkmark")
                    } else {
                        Text(kind.displayName)
                    }
                }
            }
        }

        Button {
            MacSettingsRouter.shared.select(.ai)
            openSettings()
        } label: {
            Label("配置 API Key 与供应商…", systemImage: "key")
        }
    }

    // MARK: - Page Context Floating Liquid Glass Pill

    private func contextBanner(_ ctx: AIPageContext) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let accent = MacDesignTokens.accent(for: scheme)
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
        let subtitleText = ctx.badgeSubtitle(allowingProgress: ai.allowProgressContext)

        return HStack(spacing: 10) {
            Button {
                showContextPickerSheet = true
            } label: {
                HStack(spacing: 10) {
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
                        .shadow(color: Color.black.opacity(scheme == .dark ? 0.30 : 0.12), radius: 3, y: 1)
                    } else if let studioLogoURL {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(accent.opacity(scheme == .dark ? 0.18 : 0.10))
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
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(accent.opacity(scheme == .dark ? 0.22 : 0.12))
                            Image(systemName: contextIcon(ctx))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                        .frame(width: 30, height: 30)
                    }

                    VStack(alignment: .leading, spacing: 2.5) {
                        Text(titleText)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        HStack(spacing: 5) {
                            Text(contextKindLabel(ctx))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1)
                                .background(
                                    accent.opacity(scheme == .dark ? 0.22 : 0.11),
                                    in: Capsule()
                                )
                            if let subtitleText, !subtitleText.isEmpty {
                                Text(subtitleText)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                    }

                    if isContextDrawer {
                        Spacer(minLength: 4)
                    }

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("点击切换关联的作品、厂牌或放送日程")
            .accessibilityIdentifier("mac-ai-context-switch")

            Rectangle()
                .fill(Color.primary.opacity(scheme == .dark ? 0.14 : 0.08))
                .frame(width: 0.75, height: 18)

            MacAIHoverCircleButton(
                systemImage: "xmark",
                iconSize: 9.5,
                iconWeight: .bold,
                diameter: 22,
                helpText: "清除当前页面上下文"
            ) {
                ai.clearPageContext()
                onClearPageContext?()
            }
            .accessibilityIdentifier("mac-ai-clear-context")
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .background(
            MacAIStyle.floatingPillFill(for: scheme, reduceTransparency: reduceTransparency),
            in: shape
        )
        .overlay {
            shape.strokeBorder(
                MacAIStyle.floatingPillBorder(for: scheme, focused: false),
                lineWidth: 0.8
            )
        }
        .shadow(
            color: MacAIStyle.floatingPillShadow(for: scheme, focused: false),
            radius: 12,
            y: 3
        )
        .frame(maxWidth: isContextDrawer ? .infinity : 440)
        .padding(.horizontal, isContextDrawer ? 12 : 24)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .accessibilityIdentifier("mac-ai-context-banner")
    }

    private func contextKindLabel(_ ctx: AIPageContext) -> String {
        switch ctx {
        case .subject: "当前作品"
        case .studio: "当前厂牌"
        case .credit(_, let isCharacter, _, _, _): isCharacter ? "当前角色" : "当前影人"
        case .broadcast: "当前放送"
        case .player: "正在播放"
        }
    }

    private func contextIcon(_ ctx: AIPageContext) -> String {
        switch ctx {
        case .subject: "tv"
        case .studio: "building.2.fill"
        case .credit(_, let isCharacter, _, _, _): isCharacter ? "sparkles.rectangle.stack.fill" : "person.crop.circle.fill"
        case .broadcast: "calendar.badge.clock"
        case .player: "play.rectangle.fill"
        }
    }

    // MARK: - Empty States

    private var unconfiguredEmptyState: some View {
        VStack(spacing: 16) {
            Spacer(minLength: topScrollInset)
            VStack(spacing: 6) {
                Text("先给 \(activePersona.name) 接上大脑")
                    .font(.title3.weight(.bold))
                Text("支持 DeepSeek、OpenAI、Claude、Gemini、Ollama 与 Apple 端侧模型，密钥仅保存在本机钥匙串。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            Button {
                MacSettingsRouter.shared.select(.ai)
                openSettings()
            } label: {
                Label("前往配置 AI 模型", systemImage: "sparkles")
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(MacDesignTokens.accent(for: scheme))
            .accessibilityIdentifier("mac-ai-unconfigured-cta")
            Spacer(minLength: bottomScrollInset)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var readyEmptyState: some View {
        let profile = ai.activeProfile
        let modelStatusLine: String = {
            var parts = [profile.currentModelDescriptor.displayName]
            if profile.thinkingEnabled && profile.providerKind != .appleFoundation {
                parts.append("深度思考")
            }
            return parts.joined(separator: " · ")
        }()

        return ScrollView {
            VStack(spacing: isContextDrawer ? 16 : 24) {
                Spacer(minLength: topScrollInset + (isContextDrawer ? 18 : 64))

                VStack(spacing: 7) {
                    Text(SharedAIEmptyGreetings.greeting(for: activePersona, seed: greetingSeed))
                        .font(isContextDrawer ? .title3.weight(.bold) : .title2.weight(.bold))
                        .tracking(-0.3)
                        .multilineTextAlignment(.center)

                    Text(modelStatusLine)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                let columns = isContextDrawer
                    ? [GridItem(.flexible())]
                    : [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

                LazyVGrid(columns: columns, spacing: isContextDrawer ? 10 : 12) {
                    ForEach(defaultStarterPrompts) { item in
                        MacAIStarterPromptCard(item: item, isCompact: isContextDrawer) {
                            send(item.prompt)
                        }
                    }
                }
                .frame(maxWidth: isContextDrawer ? .infinity : 660)

                if !isContextDrawer {
                    Button {
                        showPersonaSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "person.crop.circle.badge.plus")
                                .font(.caption.weight(.semibold))
                            Text("去角色契约库召唤喜欢的番剧角色或开启茶话会")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(MacDesignTokens.accent(for: scheme))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.97, pressedOpacity: 0.86))
                    .accessibilityIdentifier("mac-ai-empty-persona-cta")
                }

                Spacer(minLength: bottomScrollInset)
            }
            .padding(.horizontal, isContextDrawer ? 14 : 28)
            .frame(maxWidth: .infinity)
        }
        .scrollEdgeEffectHidden(true, for: .top)
    }

    // MARK: - Message Stream

    private var visibleMessages: [AIMessageRecord] {
        let all = ai.messages
        if all.count <= visibleMessageLimit { return all }
        return Array(all.suffix(visibleMessageLimit))
    }

    private func shouldShowTimestamp(at index: Int, in messages: [AIMessageRecord]) -> Bool {
        let current = messages[index]
        guard !current.isTopicDivider else { return false }
        guard index > 0 else { return false }
        let prev = messages[index - 1]
        if prev.isTopicDivider { return false }
        return current.createdAt.timeIntervalSince(prev.createdAt) >= 300
    }

    private struct MacChatScrollSnapshot: Equatable {
        let isNearBottom: Bool
        let isAwayFromBottom: Bool
    }

    private var messageList: some View {
        let displayed = visibleMessages
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Color.clear
                        .frame(height: topScrollInset)

                    if ai.messages.count > visibleMessageLimit {
                        HStack {
                            Spacer()
                            Button("加载更早的 \(min(50, ai.messages.count - visibleMessageLimit)) 条记录") {
                                expandedMessageLimit = visibleMessageLimit + 50
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Spacer()
                        }
                        .padding(.top, 4)
                    }

                    ForEach(Array(displayed.enumerated()), id: \.element.id) { idx, msg in
                        VStack(alignment: .leading, spacing: 10) {
                            if shouldShowTimestamp(at: idx, in: displayed) {
                                HStack {
                                    Spacer(minLength: 0)
                                    Text(SharedAIChatTimestamp.displayLabel(for: msg.createdAt))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                    Spacer(minLength: 0)
                                }
                                .padding(.top, 6)
                                .padding(.bottom, 2)
                            }
                            messageRow(msg, isLastMessage: idx == displayed.count - 1)
                        }
                        .id(msg.id)
                    }

                    if let chatError = ai.lastChatError, !chatError.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(chatError)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("重试") { ai.retryLastMessage() }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        }
                        .padding(12)
                        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    Color.clear
                        .frame(height: bottomScrollInset)
                        .id("mac-ai-bottom-anchor")
                }
                .frame(maxWidth: contentMaxWidth, alignment: .leading)
                .padding(.horizontal, isContextDrawer ? 14 : 28)
                .frame(maxWidth: .infinity)
            }
            .scrollEdgeEffectHidden(true, for: .top)
            .onScrollPhaseChange { _, newPhase in
                scrollPhase = newPhase
                if newPhase == .interacting {
                    isAutoFollowEnabled = false
                } else if newPhase == .idle && isNearBottom {
                    isAutoFollowEnabled = true
                }
            }
            .onScrollGeometryChange(for: MacChatScrollSnapshot.self) { geo in
                let visibleHeight = geo.containerSize.height - geo.contentInsets.top - geo.contentInsets.bottom
                let maxOffset = max(0, geo.contentSize.height - visibleHeight)
                let adjustedOffset = geo.contentOffset.y + geo.contentInsets.top
                let dist = max(0, maxOffset - adjustedOffset)
                return MacChatScrollSnapshot(
                    isNearBottom: dist <= 28,
                    isAwayFromBottom: dist > 140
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
                proxy.scrollTo("mac-ai-bottom-anchor", anchor: .bottom)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    proxy.scrollTo("mac-ai-bottom-anchor", anchor: .bottom)
                }
            }
            .onChange(of: ai.messages.count) { _, _ in
                if isAutoFollowEnabled && scrollPhase == .idle {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo("mac-ai-bottom-anchor", anchor: .bottom)
                    }
                }
            }
            .onChange(of: ai.messages.last?.richCards.count ?? 0) { _, _ in
                if isAutoFollowEnabled && scrollPhase == .idle {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(60))
                        guard isAutoFollowEnabled && scrollPhase == .idle else { return }
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                            proxy.scrollTo("mac-ai-bottom-anchor", anchor: .bottom)
                        }
                    }
                }
            }
            .onChange(of: ai.messages.last?.state) { _, _ in
                if isAutoFollowEnabled && scrollPhase == .idle {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(80))
                        guard isAutoFollowEnabled && scrollPhase == .idle else { return }
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                            proxy.scrollTo("mac-ai-bottom-anchor", anchor: .bottom)
                        }
                    }
                }
            }
            .onChange(of: scrollToBottomTrigger) { _, _ in
                isAutoFollowEnabled = true
                isAwayFromBottom = false
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                    proxy.scrollTo("mac-ai-bottom-anchor", anchor: .bottom)
                }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(90))
                    guard isAutoFollowEnabled && scrollPhase == .idle else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        proxy.scrollTo("mac-ai-bottom-anchor", anchor: .bottom)
                    }
                }
            }
            .onChange(of: pendingScrollTargetMessageID) { _, targetID in
                guard let targetID else { return }
                pendingScrollTargetMessageID = nil
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) {
                    proxy.scrollTo(targetID, anchor: .center)
                }
                triggerHighlight(for: targetID)
            }
            .background {
                MacAIStreamAutoFollowObserver(activeStream: ai.activeStream) {
                    if ai.isStreaming && isAutoFollowEnabled && scrollPhase == .idle {
                        proxy.scrollTo("mac-ai-bottom-anchor", anchor: .bottom)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func messageRow(_ msg: AIMessageRecord, isLastMessage: Bool) -> some View {
        let isHighlighted = highlightedMessageID == msg.id
        Group {
            if msg.isTopicDivider {
                topicDividerRow(msg)
            } else if msg.role == .user {
                userMessageRow(msg)
            } else if msg.role == .assistant {
                MacAIAssistantMessageRow(
                    model: model,
                    message: msg,
                    activeStream: (isLastMessage && msg.state == .streaming) ? ai.activeStream : nil,
                    isMultiPersona: isMultiPersonaConversation,
                    isCompact: isContextDrawer,
                    canRetry: isLastMessage && !ai.isStreaming,
                    scheme: scheme,
                    reduceTransparency: reduceTransparency,
                    reduceMotion: reduceMotion,
                    copied: copiedMessageID == msg.id,
                    onCopy: { copyMessage(msg) },
                    onToggleStar: { ai.toggleMessageStar(msg.id) },
                    onQuote: {
                        let snippet = String(msg.visibleText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(90))
                        guard !snippet.isEmpty else { return }
                        quotedReplyText = snippet
                        isInputFocused = true
                    },
                    onDelete: { ai.deleteMessage(msg.id) },
                    onRetry: { ai.retryLastMessage() },
                    onProcessExpandedChange: isLastMessage
                        ? { expanded in
                            if expanded {
                                scrollToBottomTrigger &+= 1
                            }
                        }
                        : nil,
                    onNavigate: onNavigateRoute,
                    onPlaySubject: { subject in
                        Task { await model.playSubjectFromAI(subject) }
                    },
                    onPreviewSubscriptions: { candidates in
                        beginSubscriptionPreview(candidates)
                    },
                    onRetrySourceKeyword: { subjectID, keyword in
                        model.applySourceDoctorKeyword(keyword, for: subjectID)
                        model.showToast("已应用推荐搜索词「\(keyword)」，请打开播放器或切源重试")
                        if isContextDrawer {
                            onClose?()
                        }
                    },
                    onRequestSourceSearch: { title in
                        send("帮我联网找《\(title)》能播的公开聚合片源订阅，实测后发我")
                    },
                    onApplyReviewDraft: { draft in
                        if model.subject(id: draft.subjectID) != nil {
                            pendingReviewDraft = draft
                        } else {
                            Task {
                                if await model.ensureSubjectLoadedForAI(draft.subjectID) != nil {
                                    pendingReviewDraft = draft
                                } else {
                                    SharedAIClipboard.copy(draft.draftText)
                                    model.showToast("未找到对应条目，已复制短评草稿到剪贴板")
                                }
                            }
                        }
                    }
                )
            }
        }
        .padding(.vertical, isHighlighted ? 4 : 0)
        .background(
            isHighlighted
                ? SharedAITheme.accent.opacity(scheme == .dark ? 0.20 : 0.14)
                : Color.clear,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: isHighlighted)
    }

    private func topicDividerRow(_ msg: AIMessageRecord) -> some View {
        let isTrailingUndoable = ai.hasTrailingTopicDivider && ai.messages.last?.id == msg.id && !ai.isStreaming
        return HStack(spacing: 10) {
            Rectangle()
                .fill(Color.primary.opacity(scheme == .dark ? 0.12 : 0.08))
                .frame(minWidth: 12, maxWidth: .infinity)
                .frame(height: 0.5)
            HStack(spacing: 6) {
                Text(msg.content)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("· \(SharedAIChatTimestamp.displayLabel(for: msg.createdAt))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                if isTrailingUndoable {
                    Button("撤销") {
                        ai.undoTrailingTopicDivider()
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(SharedAITheme.accent)
                    .buttonStyle(.plain)
                    .fixedSize()
                }
            }
            .layoutPriority(1)
            Rectangle()
                .fill(Color.primary.opacity(scheme == .dark ? 0.12 : 0.08))
                .frame(minWidth: 12, maxWidth: .infinity)
                .frame(height: 0.5)
        }
        .padding(.vertical, 6)
    }

    private func userMessageRow(_ msg: AIMessageRecord) -> some View {
        let isHovering = hoveredUserMessageID == msg.id
        let isCopied = copiedMessageID == msg.id
        return HStack(alignment: .center, spacing: 6) {
            Spacer(minLength: isContextDrawer ? 24 : 72)

            if !ai.isStreaming {
                HStack(spacing: 2) {
                    MacAIHoverCircleButton(
                        systemImage: isCopied ? "checkmark" : "doc.on.doc",
                        iconSize: 11.5,
                        iconWeight: .medium,
                        diameter: 26,
                        isActive: isCopied,
                        helpText: isCopied ? "已复制" : "复制消息",
                        action: { copyMessage(msg) }
                    )
                    MacAIHoverCircleButton(
                        systemImage: "pencil",
                        iconSize: 11.5,
                        iconWeight: .medium,
                        diameter: 26,
                        helpText: "编辑并重发",
                        action: { editingMessage = msg }
                    )
                    MacAIHoverCircleButton(
                        systemImage: "trash",
                        iconSize: 11.5,
                        iconWeight: .medium,
                        diameter: 26,
                        helpText: "删除消息",
                        action: { ai.deleteMessage(msg.id) }
                    )
                }
                .opacity(isHovering || isCopied ? 1 : 0)
                .allowsHitTesting(isHovering || isCopied)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovering || isCopied)
            }

            VStack(alignment: .trailing, spacing: 6) {
                if let attachment = msg.imageAttachment,
                   let nsImage = SharedAIAttachmentImageCache.image(for: msg.id, base64Data: attachment.base64Data) {
                    Button {
                        imagePreviewPayload = MacAIImagePreviewPayload(image: nsImage, caption: attachment.caption)
                    } label: {
                        Image(nsImage: nsImage)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: 220, maxHeight: 150)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
                            }
                    }
                    .buttonStyle(.plain)
                }

                if !msg.visibleText.isEmpty {
                    Text(msg.visibleText)
                        .font(.callout)
                        .foregroundStyle(SharedAIChatStyle.userBubbleText(scheme: scheme))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(
                            SharedAIChatStyle.userBubbleFill(scheme: scheme, reduceTransparency: reduceTransparency),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                        )
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contextMenu {
                Button {
                    copyMessage(msg)
                } label: {
                    Label("复制消息", systemImage: "doc.on.doc")
                }
                if !ai.isStreaming {
                    Button {
                        editingMessage = msg
                    } label: {
                        Label("编辑并重发", systemImage: "pencil")
                    }
                }
                Button(role: .destructive) {
                    ai.deleteMessage(msg.id)
                } label: {
                    Label("删除消息", systemImage: "trash")
                }
            }
        }
        .onHover { hovering in
            if hovering {
                hoveredUserMessageID = msg.id
            } else if hoveredUserMessageID == msg.id {
                hoveredUserMessageID = nil
            }
        }
    }

    private var scrollToBottomButton: some View {
        Button {
            scrollToBottomTrigger &+= 1
        } label: {
            Image(systemName: "arrow.down")
                .font(.caption.weight(.bold))
                .foregroundStyle(SharedAIChatStyle.scrollToBottomForeground(scheme: scheme))
                .frame(width: 30, height: 30)
                .background(SharedAIChatStyle.scrollToBottomFill(scheme: scheme), in: Circle())
                .shadow(color: .black.opacity(0.20), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .help("回到底部")
    }

    // MARK: - Inline Timeline Search Overlay

    private var inlineSearchOverlay: some View {
        let matches = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? []
            : ai.searchMessages(query: searchQuery)

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索对话内容、番剧名或角色…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .focused($isSearchFocused)
                if !searchQuery.isEmpty {
                    Text("\(matches.count) 条")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Button("完成") {
                    showSearchOverlay = false
                    searchQuery = ""
                }
                .controlSize(.small)
                .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Divider()
                if matches.isEmpty {
                    Text("未找到包含「\(searchQuery)」的对话")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(14)
                } else {
                    let rowList = LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(matches.prefix(30)) { match in
                            Button {
                                jumpToMessage(match)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(match.role == .user ? "我" : ai.persona(for: match.personaID).name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(match.role == .user ? SharedAITheme.accent : .primary)
                                        Spacer()
                                        Text(SharedAIChatTimestamp.displayLabel(for: match.createdAt))
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                    Text(searchSnippet(for: match.visibleText, query: searchQuery))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider().opacity(0.4)
                        }
                    }

                    if matches.count <= 4 {
                        rowList
                    } else {
                        ScrollView {
                            rowList
                        }
                        .frame(height: 260)
                    }
                }
            }
        }
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(0.22), radius: 16, y: 8)
        .frame(maxWidth: isContextDrawer ? .infinity : 540)
        .padding(.horizontal, 14)
        .padding(.top, isContextDrawer ? 54 : 12)
        .onAppear { isSearchFocused = true }
    }

    // MARK: - Muse-Style Floating Single-Pill Composer Bar

    private var composerMaxWidth: CGFloat {
        isContextDrawer ? .infinity : 740
    }

    private var floatingBottomComposer: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        let canSend = ai.isActiveProviderReady
            && (!inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || stagedAttachment != nil)
        let pillHeightControl: CGFloat = isContextDrawer ? 28 : 32

        return VStack(spacing: 8) {
            if let thumb = stagedThumbnail {
                HStack(spacing: 10) {
                    Button {
                        imagePreviewPayload = MacAIImagePreviewPayload(image: thumb, caption: stagedAttachment?.caption)
                    } label: {
                        Image(nsImage: thumb)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 52, height: 38)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("已附带图片")
                            .font(.caption.weight(.semibold))
                        Text("发送后将连同问题一起交由模型识别")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    MacAIHoverCircleButton(
                        systemImage: "xmark",
                        iconSize: 10,
                        iconWeight: .bold,
                        diameter: 22,
                        helpText: "移除图片"
                    ) {
                        stagedAttachment = nil
                        stagedThumbnail = nil
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    MacAIStyle.floatingPillFill(for: scheme, reduceTransparency: reduceTransparency),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(MacAIStyle.floatingPillBorder(for: scheme), lineWidth: 0.7)
                }
                .shadow(color: MacAIStyle.floatingPillShadow(for: scheme), radius: 10, y: 3)
                .frame(maxWidth: composerMaxWidth)
            }

            if let quoted = quotedReplyText, !quoted.isEmpty {
                SharedAIQuoteReplyBanner(previewText: quoted, scheme: scheme) {
                    quotedReplyText = nil
                }
                .frame(maxWidth: composerMaxWidth)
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
                    }
                )
                .frame(maxWidth: composerMaxWidth)
            }

            HStack(alignment: .bottom, spacing: 8) {
                composerPlusMenu(diameter: pillHeightControl)

                composerTextField

                composerTrailingAction(canSend: canSend, diameter: pillHeightControl)
            }
            .padding(.horizontal, isContextDrawer ? 10 : 12)
            .padding(.vertical, isContextDrawer ? 7 : 8)
            .background(
                MacAIStyle.floatingPillFill(for: scheme, reduceTransparency: reduceTransparency),
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    MacAIStyle.floatingPillBorder(for: scheme, focused: isInputFocused),
                    lineWidth: isInputFocused ? 1.0 : 0.65
                )
            }
            .shadow(
                color: MacAIStyle.floatingPillShadow(for: scheme, focused: isInputFocused),
                radius: isInputFocused ? 20 : 16,
                y: 4
            )
            .animation(reduceMotion ? nil : MacMotion.micro, value: isInputFocused)
            .frame(maxWidth: composerMaxWidth)
        }
        .padding(.horizontal, isContextDrawer ? 12 : 24)
        .padding(.top, 18)
        .padding(.bottom, isContextDrawer ? 14 : 20)
        .frame(maxWidth: .infinity)
        .background(alignment: .bottom) {
            MacAIEdgeBlurVeil(
                edge: .bottom,
                scheme: scheme,
                pureBlack: pureBlack,
                reduceTransparency: reduceTransparency
            )
        }
    }

    private var composerTextField: some View {
        TextField(
            ai.isActiveProviderReady
                ? (isContextDrawer ? "消息" : "消息（可拖入或 ⌘V 粘贴图片）")
                : "请先在设置中配置 AI 模型…",
            text: $inputText,
            axis: .vertical
        )
        .textFieldStyle(.plain)
        .font(isContextDrawer ? .callout : .system(size: 14.5))
        .lineLimit(1...(isContextDrawer ? 4 : 6))
        .focused($isInputFocused)
        .disabled(!ai.isActiveProviderReady)
        .onKeyPress(keys: [.return]) { press in
            if press.modifiers.contains(.shift) {
                return .ignored
            }
            if let textInput = NSApp.keyWindow?.firstResponder as? NSTextInputClient,
               textInput.hasMarkedText() {
                return .ignored
            }
            submitCurrentInput()
            return .handled
        }
        .accessibilityIdentifier("mac-ai-composer-input")
        .padding(.vertical, isContextDrawer ? 4 : 5)
    }

    private func composerPlusMenu(diameter: CGFloat) -> some View {
        MacAIHoverCircleMenu(
            systemImage: "plus",
            iconSize: isContextDrawer ? 14 : 16,
            iconWeight: .medium,
            diameter: diameter,
            isActive: stagedAttachment != nil,
            helpText: "添加图片或切换模式（支持拖拽与 ⌘V 粘贴图片）",
            accessibilityIdentifier: "mac-ai-attach-image"
        ) {
            Button {
                showContextPickerSheet = true
            } label: {
                Label(
                    currentContext == nil ? "关联作品或厂牌…" : "切换关联上下文…",
                    systemImage: "link.badge.plus"
                )
            }
            if currentContext != nil {
                Button(role: .destructive) {
                    ai.clearPageContext()
                    onClearPageContext?()
                } label: {
                    Label("解除当前关联", systemImage: "link.badge.minus")
                }
            }
            Divider()
            Button {
                showFileImporter = true
            } label: {
                Label("选择本地图片…", systemImage: "photo.on.rectangle")
            }
            Button {
                pasteClipboardImage()
            } label: {
                Label("粘贴剪贴板图片 (⌘V)", systemImage: "doc.on.clipboard")
            }
            if ai.hasSubstantiveMessages {
                Button {
                    let md = ai.exportCurrentTopicMarkdown()
                    if !md.isEmpty {
                        SharedAIClipboard.copy(md)
                        model.showToast("已复制当前话题 Markdown 到剪贴板")
                    }
                } label: {
                    Label("复制本话题为 Markdown", systemImage: "doc.richtext")
                }
            }
            if ai.activeProfile.providerKind != .appleFoundation {
                Divider()
                Toggle("深度思考", isOn: Binding(
                    get: { ai.activeProfile.thinkingEnabled },
                    set: { enabled in ai.updateActiveProfile { $0.thinkingEnabled = enabled } }
                ))
            }
            Divider()
            Button {
                showPersonaSheet = true
            } label: {
                Label("角色契约与茶话会…", systemImage: "person.crop.circle.badge.plus")
            }
            Section("快捷玩法") {
                creativePlayButtons
            }
        }
    }

    @ViewBuilder
    private var creativePlayButtons: some View {
        Button {
            send("给我播报一份今天的追更早报吧，看看今晚我追的番和热门新番更新！")
        } label: {
            Label("今日追更早报", systemImage: "newspaper")
        }
        .disabled(!ai.isActiveProviderReady)

        Button {
            send("帮我生成一份我的月度宅力报告，统计已看、在追与口味基因！")
        } label: {
            Label("月度宅力报告", systemImage: "chart.bar.xaxis")
        }
        .disabled(!ai.isActiveProviderReady)

        Button {
            send("按我的追番口味画像，帮我推荐几部还没看过的电子榨菜下饭番！")
        } label: {
            Label("电子榨菜片单", systemImage: "wand.and.stars")
        }
        .disabled(!ai.isActiveProviderReady)

        Button {
            send("我们来玩「片荒猜番小游戏」吧！你先从站内选一部高分番剧给出 3 条不剧透的线索让我猜！")
        } label: {
            Label("片荒猜番", systemImage: "gamecontroller")
        }
        .disabled(!ai.isActiveProviderReady)

        Button {
            send("我想用模糊记忆找一部很久以前看过的番，请先问我 3 个最关键的记忆线索，帮我锁定番名！")
        } label: {
            Label("记忆寻番", systemImage: "magnifyingglass.circle")
        }
        .disabled(!ai.isActiveProviderReady)
    }

    @ViewBuilder
    private func composerTrailingAction(canSend: Bool, diameter: CGFloat) -> some View {
        HStack(spacing: 4) {
            if !ai.isStreaming && ai.activeProfile.providerKind != .appleFoundation && ai.isActiveProviderReady {
                MacAIHoverCircleButton(
                    systemImage: "brain",
                    iconSize: 13.5,
                    iconWeight: .medium,
                    diameter: diameter,
                    isActive: ai.activeProfile.thinkingEnabled,
                    helpText: ai.activeProfile.thinkingEnabled ? "深度思考已开启（点击关闭）" : "深度思考已关闭（点击开启）",
                    accessibilityIdentifier: "mac-ai-composer-thinking"
                ) {
                    ai.updateActiveProfile { $0.thinkingEnabled.toggle() }
                }
            }

            if ai.isStreaming {
                Button {
                    ai.stopStreaming()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: diameter, height: diameter)
                        .background(Color.red.opacity(0.88), in: Circle())
                        .shadow(color: Color.red.opacity(0.28), radius: 5, y: 2)
                }
                .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.90, pressedOpacity: 0.90))
                .help("停止生成")
                .accessibilityIdentifier("mac-ai-stop-button")
            } else {
                Button {
                    submitCurrentInput()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(canSend ? Color.white : MacAIStyle.inactiveSendForeground(for: scheme))
                        .frame(width: diameter, height: diameter)
                        .background(
                            canSend
                                ? AnyShapeStyle(SharedAITheme.sparkleGradient)
                                : AnyShapeStyle(MacAIStyle.inactiveSendFill(for: scheme)),
                            in: Circle()
                        )
                        .shadow(color: canSend ? MacDesignTokens.accent(for: scheme).opacity(0.32) : .clear, radius: 6, y: 2)
                }
                .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.90, pressedOpacity: 0.90))
                .disabled(!canSend)
                .help("发送 (Enter)")
                .accessibilityIdentifier("mac-ai-send-button")
            }
        }
    }

    private var dropOverlay: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 36))
                .foregroundStyle(SharedAITheme.accent)
            Text("松开以附带图片提问")
                .font(.headline)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(SharedAITheme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .padding(16)
        }
        .allowsHitTesting(false)
    }

    // MARK: - Actions

    private func submitCurrentInput() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || stagedAttachment != nil else { return }
        if let exactCmd = SharedAISlashCommand(rawValue: trimmed), stagedAttachment == nil {
            handleSlashCommand(exactCmd)
            return
        }
        let attachment = stagedAttachment
        let quote = quotedReplyText
        inputText = ""
        stagedAttachment = nil
        stagedThumbnail = nil
        quotedReplyText = nil
        var finalPrompt = trimmed.isEmpty && attachment != nil ? "帮我看看这张图片里的内容" : trimmed
        if let quote, !quote.isEmpty {
            finalPrompt = "【引用回复：「\(quote)」】\n\(finalPrompt)"
        }
        send(finalPrompt, attachment: attachment)
    }

    private func handleSlashCommand(_ cmd: SharedAISlashCommand) {
        inputText = ""
        switch cmd {
        case .recap:
            if let ctx = currentContext {
                send("帮我无剧透梳理一下「\(ctx.badgeTitle)」目前的前情回顾与核心看点")
            } else {
                send("帮我回顾一下我最近在追的几部番的进度和看点")
            }
        case .report:
            send("帮我生成一份今年宅力报告，统计已看、在追与口味基因")
        case .recommend:
            send("按我的追番口味画像，帮我推荐 3 部还没看过的高分番")
        case .sourceDoctor:
            if let ctx = currentContext {
                send("帮我排查一下「\(ctx.badgeTitle)」的片源和可用订阅")
            } else {
                send("帮我检查当前片源订阅状态并推荐可用的公开聚合订阅")
            }
        case .newTopic:
            _ = ai.startNewTopic(context: currentContext)
        case .clearContext:
            ai.clearPageContext()
            onClearPageContext?()
        case .exportMarkdown:
            let md = ai.exportCurrentTopicMarkdown()
            if !md.isEmpty {
                SharedAIClipboard.copy(md)
                model.showToast("已复制当前话题 Markdown 到剪贴板")
            } else {
                model.showToast("当前话题暂无可导出内容")
            }
        }
    }

    private func send(_ prompt: String, attachment: AIImageAttachment? = nil) {
        isAutoFollowEnabled = true
        ai.sendMessage(
            prompt,
            pageContext: currentContext,
            imageAttachment: attachment
        )
    }

    private func toggleSearchOverlay() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            showSearchOverlay.toggle()
            if !showSearchOverlay {
                searchQuery = ""
            }
        }
    }

    private func jumpToMessage(_ target: AIMessageRecord) {
        showSearchOverlay = false
        searchQuery = ""
        isAutoFollowEnabled = false
        if let idx = ai.messages.firstIndex(where: { $0.id == target.id }) {
            let needed = ai.messages.count - idx + 6
            if needed > visibleMessageLimit {
                expandedMessageLimit = needed
            }
        }
        pendingScrollTargetMessageID = target.id
    }

    private func triggerHighlight(for messageID: String) {
        highlightClearTask?.cancel()
        highlightedMessageID = messageID
        highlightClearTask = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            highlightedMessageID = nil
        }
    }

    private func copyMessage(_ msg: AIMessageRecord) {
        SharedAIClipboard.copy(msg.visibleText)
        copiedMessageID = msg.id
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copiedMessageID == msg.id { copiedMessageID = nil }
        }
    }

    private func searchSnippet(for rawText: String, query: String) -> String {
        let cleaned = rawText
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "\n", with: " ")
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty,
              let range = cleaned.range(of: trimmedQuery, options: .caseInsensitive) else {
            return cleaned
        }
        let start = cleaned.index(range.lowerBound, offsetBy: -24, limitedBy: cleaned.startIndex) ?? cleaned.startIndex
        let end = cleaned.index(range.upperBound, offsetBy: 64, limitedBy: cleaned.endIndex) ?? cleaned.endIndex
        let prefix = start > cleaned.startIndex ? "…" : ""
        let suffix = end < cleaned.endIndex ? "…" : ""
        return prefix + String(cleaned[start..<end]) + suffix
    }

    private func beginSubscriptionPreview(_ candidates: [AISourceCandidateCardData]) {
        guard !candidates.isEmpty else { return }
        subscriptionPreviewQueue = Array(candidates.dropFirst())
        activePreviewCandidate = candidates.first
    }

    private func advanceSubscriptionPreviewQueue() {
        guard !subscriptionPreviewQueue.isEmpty else { return }
        activePreviewCandidate = subscriptionPreviewQueue.removeFirst()
    }

    private func pasteClipboardImage() {
        if let data = SharedAIClipboard.readClipboardImageData() {
            stageImageData(data, caption: "剪贴板图片")
        } else {
            model.showToast("剪贴板中暂无图片")
        }
    }

    private func handleImageImport(_ result: Result<[URL], any Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if let data = try? Data(contentsOf: url) {
            stageImageData(data, caption: url.lastPathComponent)
        }
    }

    private func handleImageDrop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else {
                        url = item as? URL
                    }
                    guard let url, let data = try? Data(contentsOf: url) else { return }
                    Task { @MainActor in
                        stageImageData(data, caption: url.lastPathComponent)
                    }
                }
                return true
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in
                        stageImageData(data, caption: "拖入图片")
                    }
                }
                return true
            }
        }
        return false
    }

    private func stageImageData(_ data: Data, caption: String?) {
        guard let thumb = NSImage(data: data) else {
            model.showToast("无法解析该图片格式")
            return
        }
        let profile = ai.activeProfile
        let willUseVision = profile.currentModelDescriptor.supportsVision || profile.providerKind == .deepseek
        if willUseVision {
            guard let attachment = SharedAIImageCodec.makeAttachment(from: data, caption: caption) else {
                model.showToast("无法解析该图片格式")
                return
            }
            stagedAttachment = attachment
            stagedThumbnail = thumb
        } else {
            // Run offline Vision OCR asynchronously for text-only models (e.g. Ollama/text-only).
            stagedThumbnail = thumb
            Task {
                if let attachment = await SharedAIImageCodec.prepareAttachment(
                    from: data,
                    caption: caption,
                    needsOCRFallback: true
                ) {
                    stagedAttachment = attachment
                } else {
                    stagedThumbnail = nil
                    model.showToast("无法解析该图片格式")
                }
            }
        }
    }
}

private struct MacAIStreamAutoFollowObserver: View {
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

// MARK: - Assistant Message Row (Isolated Hot-Channel Observation)

private struct MacAIAssistantMessageRow: View {
    @Bindable var model: AppModel
    let message: AIMessageRecord
    let activeStream: AIActiveStreamState?
    let isMultiPersona: Bool
    let isCompact: Bool
    let canRetry: Bool
    let scheme: ColorScheme
    let reduceTransparency: Bool
    let reduceMotion: Bool
    let copied: Bool
    let onCopy: () -> Void
    let onToggleStar: () -> Void
    let onQuote: () -> Void
    let onDelete: () -> Void
    let onRetry: () -> Void
    var onProcessExpandedChange: ((Bool) -> Void)? = nil
    let onNavigate: (AppRoute) -> Void
    let onPlaySubject: (Subject) -> Void
    let onPreviewSubscriptions: ([AISourceCandidateCardData]) -> Void
    let onRetrySourceKeyword: (String, String) -> Void
    let onRequestSourceSearch: (String) -> Void
    let onApplyReviewDraft: (AIReviewDraftCardData) -> Void

    @State private var isReasoningExpanded = false
    @State private var isHoveringRow = false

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

    private var showsProcessSection: Bool {
        isActiveStreamRow || !liveReasoning.isEmpty || !liveToolNotes.isEmpty || !liveToolTraces.isEmpty
    }

    private var persona: AIPersona {
        model.ai.persona(for: message.personaID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isMultiPersona {
                HStack(spacing: 6) {
                    SharedAIAvatar(persona: persona, size: 22)
                    Text(persona.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 4)
            }

            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 10) {
                    if showsProcessSection {
                        SharedAIProcessSection(
                            reasoning: liveReasoning,
                            toolStatusNotes: liveToolNotes,
                            toolTraces: liveToolTraces,
                            activeToolStatus: liveActiveTool,
                            isStreaming: isActiveStreamRow,
                            hasVisibleReply: !liveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                            isExpanded: $isReasoningExpanded,
                            scheme: scheme,
                            reduceMotion: reduceMotion
                        )
                        .onChange(of: isReasoningExpanded) { _, expanded in
                            onProcessExpandedChange?(expanded)
                        }
                    }

                    if !liveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        SharedAIMarkdownView(
                            text: liveText,
                            scheme: scheme,
                            style: .editorial,
                            expandsToFullWidth: false
                        )
                    }

                    if case .failed(let err) = message.state {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("重试", action: onRetry)
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        }
                    }
                }
                .padding(.horizontal, isCompact ? 14 : 18)
                .padding(.vertical, isCompact ? 11 : 14)
                .background(
                    MacAIStyle.assistantBubbleFill(for: scheme, reduceTransparency: reduceTransparency),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
                .frame(maxWidth: isCompact ? .infinity : 640, alignment: .leading)
                .contextMenu {
                    if !liveText.isEmpty {
                        Button(action: onCopy) {
                            Label(copied ? "已复制" : "复制回复", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                        Button(action: onQuote) {
                            Label("引用回复", systemImage: "quote.bubble")
                        }
                        Button(action: onToggleStar) {
                            Label(
                                message.isStarred ? "取消星标收藏" : "星标收藏",
                                systemImage: message.isStarred ? "star.slash" : "star"
                            )
                        }
                    }
                    if canRetry {
                        Button(action: onRetry) {
                            Label("重新生成", systemImage: "arrow.counterclockwise")
                        }
                    }
                    Divider()
                    Button(role: .destructive, action: onDelete) {
                        Label("删除消息", systemImage: "trash")
                    }
                }

                if !isCompact && !isActiveStreamRow && !liveText.isEmpty {
                    HStack(spacing: 2) {
                        MacAIHoverCircleButton(
                            systemImage: copied ? "checkmark" : "doc.on.doc",
                            iconSize: 11.5,
                            iconWeight: .medium,
                            diameter: 26,
                            isActive: copied,
                            helpText: copied ? "已复制" : "复制回复",
                            action: onCopy
                        )
                        if canRetry {
                            MacAIHoverCircleButton(
                                systemImage: "arrow.uturn.backward",
                                iconSize: 11.5,
                                iconWeight: .medium,
                                diameter: 26,
                                helpText: "重新生成",
                                action: onRetry
                            )
                        }
                        MacAIHoverCircleMenu(
                            systemImage: "ellipsis",
                            iconSize: 12,
                            iconWeight: .medium,
                            diameter: 26,
                            helpText: "更多操作"
                        ) {
                            Button(action: onCopy) {
                                Label("复制回复", systemImage: "doc.on.doc")
                            }
                            Button(action: onQuote) {
                                Label("引用回复", systemImage: "quote.bubble")
                            }
                            Button(action: onToggleStar) {
                                Label(
                                    message.isStarred ? "取消星标收藏" : "星标收藏",
                                    systemImage: message.isStarred ? "star.slash" : "star"
                                )
                            }
                            if canRetry {
                                Button(action: onRetry) {
                                    Label("重新生成", systemImage: "arrow.counterclockwise")
                                }
                            }
                            Divider()
                            Button(role: .destructive, action: onDelete) {
                                Label("删除消息", systemImage: "trash")
                            }
                        }
                        if message.isStarred {
                            Image(systemName: "star.fill")
                                .font(.caption2)
                                .foregroundStyle(SharedAITheme.ratingGold)
                        }
                    }
                    .opacity(isHoveringRow || copied || message.isStarred ? 1 : 0)
                    .allowsHitTesting(isHoveringRow || copied || message.isStarred)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHoveringRow || copied)
                }

                if !isCompact {
                    Spacer(minLength: 0)
                }
            }

            if !isActiveStreamRow && !message.richCards.isEmpty {
                SharedAIRichCardsRail(
                    model: model,
                    cards: message.richCards,
                    scheme: scheme,
                    messageID: message.id,
                    onNavigate: onNavigate,
                    onPlaySubject: onPlaySubject,
                    onPreviewSubscriptions: onPreviewSubscriptions,
                    onRetrySourceKeyword: onRetrySourceKeyword,
                    onRequestSourceSearch: onRequestSourceSearch,
                    onApplyReviewDraft: onApplyReviewDraft
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onHover { inside in
            isHoveringRow = inside
        }
    }
}

// MARK: - Searchable Model Picker Sheet (> 8 Models)

private struct MacAIModelPickerSheet: View {
    @Bindable var ai: AICompanionModel
    let onDismiss: () -> Void
    @State private var query = ""

    private var filteredModels: [AIModelDescriptor] {
        let all = ai.activeProfile.effectiveModels
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return all }
        return all.filter {
            $0.displayName.localizedCaseInsensitiveContains(trimmed)
                || $0.id.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("选择 \(ai.activeProfile.providerKind.displayName) 模型")
                    .font(.headline)
                Spacer()
                Button("完成", action: onDismiss)
                    .keyboardShortcut(.cancelAction)
                    .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            TextField("筛选模型 ID 或名称…", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(12)
            List(filteredModels) { item in
                Button {
                    ai.updateActiveProfile { $0.modelID = item.id }
                    onDismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.displayName).font(.callout.weight(.medium))
                            if item.displayName != item.id {
                                Text(item.id).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if item.id == ai.activeProfile.modelID {
                            Image(systemName: "checkmark")
                                .foregroundStyle(SharedAITheme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(minWidth: 420, idealWidth: 460, minHeight: 420, idealHeight: 500)
    }
}

// MARK: - Image Lightbox Sheet

struct MacAIImageLightboxSheet: View {
    let image: NSImage
    let caption: String?
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(caption ?? "图片预览")
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button("关闭", action: onClose)
                    .keyboardShortcut(.cancelAction)
                    .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.92))
        }
        .frame(minWidth: 560, idealWidth: 760, minHeight: 420, idealHeight: 560)
    }
}

private struct MacAIConditionalEscapeShortcut: ViewModifier {
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.keyboardShortcut(.escape, modifiers: [])
        } else {
            content
        }
    }
}

/// Attaches window-toolbar items and `.toolbarBackground(.hidden)` ONLY for
/// the full-screen sidebar AI destination. When hosted inside `.inspector`
/// (`isContextDrawer == true`), emitting zero toolbar preferences prevents
/// competing `AppKitWindowController.updateToolbarBridge` updates against the
/// active detail column during split-view animations.
private struct MacAIMainChatToolbarModifier: ViewModifier {
    let enabled: Bool
    let hasSubstantiveMessages: Bool
    let onSearch: () -> Void
    let onNewTopic: () -> Void
    let onPersonas: () -> Void
    let onSettings: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        content
            .background {
                if enabled {
                    Color.clear
                        .toolbarBackground(.hidden, for: .windowToolbar)
                }
            }
            .toolbar {
                if enabled {
                    ToolbarSpacer(.flexible)
                    ToolbarItemGroup(placement: .primaryAction) {
                        if hasSubstantiveMessages {
                            Button(action: onSearch) {
                                Label("搜索", systemImage: "magnifyingglass")
                            }
                            .help("搜索对话记录 (⌘F)")
                            .accessibilityIdentifier("mac-ai-search-toggle")

                            Button(action: onNewTopic) {
                                Label("新话题", systemImage: "plus.bubble")
                            }
                            .help("插入新话题分隔线（截断模型上下文，保留历史记录）")
                            .accessibilityIdentifier("mac-ai-new-topic")
                        }

                        Button(action: onPersonas) {
                            Label("角色契约", systemImage: "person.crop.circle.badge.plus")
                        }
                        .help("管理角色契约与双人茶话会")
                        .accessibilityIdentifier("mac-ai-open-personas")

                        Button(action: onSettings) {
                            Label("设置", systemImage: "gearshape")
                        }
                        .help("看板娘设置 (⌘,)")
                        .accessibilityIdentifier("mac-ai-open-settings")
                    }
                }
            }
    }
}

private struct MacAIEditMessageSheet: View {
    let message: AIMessageRecord
    let accent: Color
    let onCancel: () -> Void
    let onSubmit: (String) -> Void

    @State private var draft: String

    init(
        message: AIMessageRecord,
        accent: Color,
        onCancel: @escaping () -> Void,
        onSubmit: @escaping (String) -> Void
    ) {
        self.message = message
        self.accent = accent
        self.onCancel = onCancel
        self.onSubmit = onSubmit
        _draft = State(initialValue: message.visibleText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("编辑并重新发送")
                .font(.headline)
            TextEditor(text: $draft)
                .font(.callout)
                .frame(minHeight: 96, maxHeight: 180)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                }
            Text("重发后将重新生成这条消息之后的回复。")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("保存并重发") {
                    onSubmit(draft)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && message.imageAttachment == nil)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(18)
        .frame(minWidth: 420, idealWidth: 480)
    }
}

private struct MacAIChatClippingModifier: ViewModifier {
    let isContextDrawer: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isContextDrawer {
            content
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        } else {
            content
                .ignoresSafeArea(.container, edges: .top)
        }
    }
}
#endif
