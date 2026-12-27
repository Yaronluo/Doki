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

    @State private var inputText = ""
    @State private var showSearchOverlay = false
    @State private var searchQuery = ""
    @State private var pendingScrollTargetMessageID: String?
    @State private var highlightedMessageID: String?
    @State private var highlightClearTask: Task<Void, Never>?

    @State private var showPersonaSheet = false
    @State private var showModelPickerSheet = false
    @State private var showFileImporter = false
    @State private var isDropTargeted = false

    @State private var stagedAttachment: AIImageAttachment?
    @State private var stagedThumbnail: NSImage?
    @State private var imagePreviewPayload: MacAIImagePreviewPayload?

    @State private var subscriptionPreviewQueue: [AISourceCandidateCardData] = []
    @State private var activePreviewCandidate: AISourceCandidateCardData?
    @State private var lastSubscriptionCommitted = false
    @State private var pendingReviewDraft: AIReviewDraftCardData?

    @State private var isAutoFollowEnabled = true
    @State private var isAwayFromBottom = false
    @State private var visibleMessageLimit = 60
    @State private var greetingSeed = Int.random(in: 0..<100)
    @State private var copiedMessageID: String?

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

    private var defaultStarterPrompts: [(icon: String, title: String, prompt: String)] {
        if let ctx = currentContext {
            let prompts = ctx.quickPrompts(allowingProgress: ai.allowProgressContext)
            if !prompts.isEmpty {
                let icons = ["sparkles", "map", "person.2.wave.2", "square.and.pencil"]
                return Array(prompts.prefix(4).enumerated()).map { idx, text in
                    (icons[idx % icons.count], text, text)
                }
            }
        }
        return [
            ("sparkles.tv.fill", "今晚有什么更新？", "帮我查一下今天有哪些动画放送更新，有没有我在追的？"),
            ("globe", "帮我找在线片源", "帮我联网找几个能看新番的公开聚合订阅链接，先在本地实测校验再发我"),
            ("magnifyingglass", "站内查番与厂牌", "帮我查一下京阿尼的代表作，推荐几部高分作品"),
            ("brain.head.profile", "我的追番清单", "看看我目前「在看」清单里有哪些番，给我聊聊看番建议")
        ]
    }

    private var contentMaxWidth: CGFloat {
        isContextDrawer ? .infinity : 820
    }

    var body: some View {
        ZStack(alignment: .top) {
            stageBackground

            VStack(spacing: 0) {
                if isContextDrawer {
                    headerChrome
                    Divider().opacity(scheme == .dark ? 0.14 : 0.22)
                }

                if let ctx = currentContext {
                    contextBanner(ctx)
                }

                ZStack(alignment: .bottomTrailing) {
                    Group {
                        if !ai.isActiveProviderReady {
                            unconfiguredEmptyState
                        } else if !ai.hasSubstantiveMessages {
                            readyEmptyState
                        } else {
                            messageList
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if isAwayFromBottom && ai.hasSubstantiveMessages {
                        scrollToBottomButton
                            .padding(.trailing, isContextDrawer ? 16 : 28)
                            .padding(.bottom, 12)
                            .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    }
                }

                composerArea
            }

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
        .toolbar {
            if !isContextDrawer {
                ToolbarItemGroup(placement: .navigation) {
                    personaAndTeaPartyMenu
                    modelSelectorMenu
                }
                ToolbarSpacer(.flexible)
                ToolbarItemGroup(placement: .primaryAction) {
                    if ai.hasSubstantiveMessages {
                        Button {
                            toggleSearchOverlay()
                        } label: {
                            Label("搜索对话记录", systemImage: "magnifyingglass")
                        }
                        .help("搜索对话记录 (⌘F)")
                        .accessibilityIdentifier("mac-ai-search-toggle")

                        Button {
                            _ = ai.startNewTopic(context: currentContext)
                        } label: {
                            Label("新话题", systemImage: "plus.bubble")
                        }
                        .help("插入新话题分隔线（截断模型上下文，保留历史记录）")
                        .accessibilityIdentifier("mac-ai-new-topic")
                    }

                    Button {
                        MacSettingsRouter.shared.select(.ai)
                        openSettings()
                    } label: {
                        Label("看板娘设置", systemImage: "gearshape")
                    }
                    .help("看板娘设置 (⌘,)")
                    .accessibilityIdentifier("mac-ai-open-settings")
                }
            }
        }
        .onAppear {
            if let initialPageContext {
                ai.stagePageContext(initialPageContext)
            }
            if !isContextDrawer {
                ai.restoreActiveConversationContextIfNeeded()
            }
        }
        .onChange(of: initialPageContext) { _, newCtx in
            if let newCtx {
                ai.stagePageContext(newCtx)
            }
        }
        .sheet(isPresented: $showPersonaSheet) {
            MacAIPersonaSheet(model: model) { showPersonaSheet = false }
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
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: false
        ) { result in
            handleImageImport(result)
        }
        .background {
            // Hidden keyboard shortcut bridge for ⌘F timeline search
            Button("") {
                toggleSearchOverlay()
            }
            .keyboardShortcut("f", modifiers: .command)
            .opacity(0)
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(isContextDrawer ? "mac-ai-context-drawer" : "mac-ai-chat-root")
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    // MARK: - Stage Background

    @ViewBuilder
    private var stageBackground: some View {
        if reduceTransparency || (scheme == .dark && pureBlack) {
            SharedAITheme.background(for: scheme, pureBlack: pureBlack)
                .ignoresSafeArea()
        } else {
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                LinearGradient(
                    colors: [
                        SharedAITheme.accent.opacity(scheme == .dark ? 0.08 : 0.05),
                        Color(dokiHex: "5A7CF8").opacity(scheme == .dark ? 0.05 : 0.03),
                        Color.clear
                    ],
                    startPoint: .topTrailing,
                    endPoint: .bottomLeading
                )
            }
            .ignoresSafeArea()
        }
    }

    // MARK: - Header Chrome

    private var headerChrome: some View {
        HStack(spacing: isContextDrawer ? 6 : 10) {
            personaAndTeaPartyMenu

            modelSelectorMenu

            Spacer(minLength: 4)

            if isContextDrawer {
                HStack(spacing: 4) {
                    Menu {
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
                            MacSettingsRouter.shared.select(.ai)
                            openSettings()
                        } label: {
                            Label("看板娘设置…", systemImage: "gearshape")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .contentShape(Circle())
                    .fixedSize()
                    .help("更多操作")
                    .accessibilityIdentifier("mac-ai-drawer-more")

                    if let onExpandFullScreen {
                        Button(action: onExpandFullScreen) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("在主视图展开看板娘")
                        .accessibilityIdentifier("mac-ai-drawer-expand")
                    }

                    if let onClose {
                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .modifier(MacAIConditionalEscapeShortcut(enabled: !showSearchOverlay))
                        .help("关闭抽屉 (Esc)")
                        .accessibilityIdentifier("mac-ai-drawer-close")
                    }
                }
                .layoutPriority(2)
            } else {
                if ai.hasSubstantiveMessages {
                    Button {
                        toggleSearchOverlay()
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(showSearchOverlay ? SharedAITheme.accent : .secondary)
                            .frame(width: 28, height: 28)
                            .background(
                                showSearchOverlay ? SharedAITheme.accent.opacity(0.14) : Color.clear,
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .help("搜索对话记录 (⌘F)")
                    .accessibilityIdentifier("mac-ai-search-toggle")

                    Button {
                        _ = ai.startNewTopic(context: currentContext)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus.bubble")
                                .font(.system(size: 12, weight: .semibold))
                            Text("新话题")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("插入新话题分隔线（截断模型上下文，保留历史记录）")
                    .accessibilityIdentifier("mac-ai-new-topic")
                }

                Button {
                    MacSettingsRouter.shared.select(.ai)
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help("看板娘设置 (⌘,)")
                .accessibilityIdentifier("mac-ai-open-settings")
            }
        }
        .padding(.horizontal, isContextDrawer ? 12 : 20)
        .padding(.vertical, isContextDrawer ? 8 : 10)
    }

    private var personaAndTeaPartyMenu: some View {
        let teaPartner = ai.teaPartySecondPersonaID.flatMap { id in
            ai.personas.first(where: { $0.id == id && $0.id != activePersona.id })
        }

        return Menu {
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
        } label: {
            HStack(spacing: isContextDrawer ? 6 : 8) {
                ZStack {
                    SharedAIAvatar(persona: activePersona, size: isContextDrawer ? 24 : 28)
                    SharedAIAvatarAuraRing(size: isContextDrawer ? 22 : 26, isActive: ai.isStreaming)
                }
                if let teaPartner {
                    SharedAIAvatar(persona: teaPartner, size: isContextDrawer ? 19 : 22)
                        .offset(x: -10)
                        .padding(.trailing, -8)
                }

                HStack(spacing: 3) {
                    Text(teaPartner.map { "\(activePersona.name) × \($0.name)" } ?? activePersona.name)
                        .font(isContextDrawer ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, isContextDrawer ? 7 : 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(scheme == .dark ? 0.06 : 0.04), in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(maxWidth: isContextDrawer ? 122 : nil, alignment: .leading)
        .accessibilityIdentifier("mac-ai-persona-menu")
    }

    private var modelSelectorMenu: some View {
        let profile = ai.activeProfile
        let models = profile.effectiveModels
        let modelLabel = profile.currentModelDescriptor.displayName

        return Menu {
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
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(ai.isActiveProviderReady ? Color.green : Color.orange)
                    .frame(width: 6, height: 6)
                Text(modelLabel)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if profile.thinkingEnabled && profile.providerKind != .appleFoundation {
                    Image(systemName: "brain")
                        .font(.system(size: 10))
                        .foregroundStyle(SharedAITheme.accent)
                }
            }
            .padding(.horizontal, isContextDrawer ? 7 : 9)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(scheme == .dark ? 0.06 : 0.04), in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(maxWidth: isContextDrawer ? 124 : 210, alignment: .leading)
        .accessibilityIdentifier("mac-ai-model-menu")
    }

    // MARK: - Page Context Banner

    private func contextBanner(_ ctx: AIPageContext) -> some View {
        HStack(spacing: 8) {
            Image(systemName: contextIcon(ctx))
                .font(.caption.weight(.semibold))
                .foregroundStyle(SharedAITheme.accent)
            Text(ctx.badgeTitle(allowingProgress: ai.allowProgressContext))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            if let sub = ctx.badgeSubtitle(allowingProgress: ai.allowProgressContext), !sub.isEmpty {
                Text("· \(sub)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                ai.clearPageContext()
                onClearPageContext?()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("清除当前页面上下文")
        }
        .padding(.horizontal, isContextDrawer ? 14 : 20)
        .padding(.vertical, 7)
        .background(SharedAITheme.accent.opacity(scheme == .dark ? 0.12 : 0.07))
        .accessibilityIdentifier("mac-ai-context-banner")
    }

    private func contextIcon(_ ctx: AIPageContext) -> String {
        switch ctx {
        case .subject: "tv"
        case .studio: "building.2.fill"
        case .broadcast: "calendar.badge.clock"
        case .player: "play.rectangle.fill"
        }
    }

    // MARK: - Empty States

    private var unconfiguredEmptyState: some View {
        VStack(spacing: 16) {
            SharedAIAvatar(persona: activePersona, size: 64)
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
            .tint(SharedAITheme.accent)
            .accessibilityIdentifier("mac-ai-unconfigured-cta")
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var readyEmptyState: some View {
        ScrollView {
            VStack(spacing: 20) {
                Spacer(minLength: isContextDrawer ? 24 : 56)

                SharedAIAvatar(persona: activePersona, size: isContextDrawer ? 56 : 72)

                VStack(spacing: 6) {
                    Text(SharedAIEmptyGreetings.greeting(for: activePersona, seed: greetingSeed))
                        .font(isContextDrawer ? .headline.weight(.bold) : .title2.weight(.bold))
                        .multilineTextAlignment(.center)
                    Text("支持站内查番、声优厂牌考据、追番建议、联网寻源、看图提问与双人茶话会")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                let columns = isContextDrawer
                    ? [GridItem(.flexible())]
                    : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(Array(defaultStarterPrompts.enumerated()), id: \.offset) { _, item in
                        Button {
                            send(item.prompt)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: item.icon)
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(SharedAITheme.accent)
                                    .frame(width: 24)
                                Text(item.title)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.up.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(
                                SharedAIChatStyle.assistantBubbleFill(scheme: scheme, reduceTransparency: reduceTransparency),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        SharedAIChatStyle.assistantBubbleBorder(scheme: scheme, reduceTransparency: reduceTransparency),
                                        lineWidth: 0.65
                                    )
                            }
                        }
                        .buttonStyle(SharedAIPressableStyle())
                    }
                }
                .frame(maxWidth: isContextDrawer ? .infinity : 640)
            }
            .padding(.horizontal, isContextDrawer ? 16 : 28)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Message Stream

    private var visibleMessages: [AIMessageRecord] {
        let all = ai.messages
        if all.count <= visibleMessageLimit { return all }
        return Array(all.suffix(visibleMessageLimit))
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if ai.messages.count > visibleMessageLimit {
                        HStack {
                            Spacer()
                            Button("加载更早的 \(min(50, ai.messages.count - visibleMessageLimit)) 条记录") {
                                visibleMessageLimit += 50
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Spacer()
                        }
                        .padding(.top, 8)
                    }

                    ForEach(visibleMessages) { msg in
                        messageRow(msg)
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
                        .frame(height: 12)
                        .id("mac-ai-bottom-anchor")
                        .onAppear { isAwayFromBottom = false }
                        .onDisappear { isAwayFromBottom = true }
                }
                .frame(maxWidth: contentMaxWidth, alignment: .leading)
                .padding(.horizontal, isContextDrawer ? 14 : 28)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            .onAppear {
                proxy.scrollTo("mac-ai-bottom-anchor", anchor: .bottom)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    proxy.scrollTo("mac-ai-bottom-anchor", anchor: .bottom)
                }
            }
            .onChange(of: ai.messages.count) { _, _ in
                if isAutoFollowEnabled {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo("mac-ai-bottom-anchor", anchor: .bottom)
                    }
                }
            }
            .onChange(of: ai.activeStream.textUpdateTick) { _, _ in
                if isAutoFollowEnabled && !isAwayFromBottom {
                    proxy.scrollTo("mac-ai-bottom-anchor", anchor: .bottom)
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
        }
    }

    @ViewBuilder
    private func messageRow(_ msg: AIMessageRecord) -> some View {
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
                    activeStream: ai.activeStream,
                    isMultiPersona: isMultiPersonaConversation,
                    isCompact: isContextDrawer,
                    scheme: scheme,
                    reduceTransparency: reduceTransparency,
                    reduceMotion: reduceMotion,
                    copied: copiedMessageID == msg.id,
                    onCopy: { copyMessage(msg) },
                    onDelete: { ai.deleteMessage(msg.id) },
                    onRetry: { ai.retryLastMessage() },
                    onNavigate: onNavigateRoute,
                    onPlaySubject: { subject in
                        Task { await model.playSubjectFromAI(subject) }
                    },
                    onPreviewSubscriptions: { candidates in
                        beginSubscriptionPreview(candidates)
                    },
                    onRetrySourceKeyword: { subjectID, keyword in
                        model.applySourceDoctorKeyword(keyword, for: subjectID)
                    },
                    onRequestSourceSearch: { title in
                        send("帮我联网找《\(title)》能播的公开聚合片源订阅，实测后发我")
                    },
                    onApplyReviewDraft: { draft in
                        pendingReviewDraft = draft
                    }
                )
            }
        }
        .padding(.vertical, isHighlighted ? 4 : 0)
        .background(
            isHighlighted
                ? SharedAITheme.accent.opacity(scheme == .dark ? 0.20 : 0.14)
                : Color.clear,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: isHighlighted)
    }

    private func topicDividerRow(_ msg: AIMessageRecord) -> some View {
        let isTrailingUndoable = ai.hasTrailingTopicDivider && ai.messages.last?.id == msg.id && !ai.isStreaming
        return HStack(spacing: 10) {
            Rectangle()
                .fill(Color.primary.opacity(scheme == .dark ? 0.12 : 0.08))
                .frame(height: 0.5)
            HStack(spacing: 6) {
                Text(msg.content)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Text("· \(SharedAIChatTimestamp.displayLabel(for: msg.createdAt))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                if isTrailingUndoable {
                    Button("撤销") {
                        ai.undoTrailingTopicDivider()
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(SharedAITheme.accent)
                    .buttonStyle(.plain)
                }
            }
            .fixedSize()
            Rectangle()
                .fill(Color.primary.opacity(scheme == .dark ? 0.12 : 0.08))
                .frame(height: 0.5)
        }
        .padding(.vertical, 6)
    }

    private func userMessageRow(_ msg: AIMessageRecord) -> some View {
        HStack {
            Spacer(minLength: isContextDrawer ? 36 : 96)
            VStack(alignment: .trailing, spacing: 6) {
                if let attachment = msg.imageAttachment,
                   let data = Data(base64Encoded: attachment.base64Data),
                   let nsImage = NSImage(data: data) {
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
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(
                            SharedAIChatStyle.userBubbleFill(scheme: scheme, reduceTransparency: reduceTransparency),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                        )
                }
            }
            .contextMenu {
                Button {
                    copyMessage(msg)
                } label: {
                    Label("复制消息", systemImage: "doc.on.doc")
                }
                Button(role: .destructive) {
                    ai.deleteMessage(msg.id)
                } label: {
                    Label("删除消息", systemImage: "trash")
                }
            }
        }
    }

    private var scrollToBottomButton: some View {
        Button {
            isAutoFollowEnabled = true
            isAwayFromBottom = false
            pendingScrollTargetMessageID = "mac-ai-bottom-anchor"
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

    // MARK: - Composer Bar (Enter Send, Shift+Enter Newline, ⌘V Paste Image, Drag & Drop)

    private var composerArea: some View {
        VStack(spacing: 8) {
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
                    Button {
                        stagedAttachment = nil
                        stagedThumbnail = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("移除图片")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    SharedAIChatStyle.assistantBubbleFill(scheme: scheme, reduceTransparency: reduceTransparency),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .frame(maxWidth: contentMaxWidth)
            }

            HStack(alignment: .bottom, spacing: 8) {
                Button {
                    showFileImporter = true
                } label: {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("添加本地图片（也可直接拖拽或粘贴剪贴板图片）")
                .accessibilityIdentifier("mac-ai-attach-image")

                Button {
                    pasteClipboardImage()
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("粘贴剪贴板中的图片")

                TextField(
                    ai.isActiveProviderReady
                        ? (isContextDrawer ? "和 \(activePersona.name) 聊聊…" : "和 \(activePersona.name) 聊聊（支持拖入图片，Enter 发送）…")
                        : "请先在设置中配置 AI 模型…",
                    text: $inputText,
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(.callout)
                .lineLimit(1...5)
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
                .padding(.vertical, 5)

                if ai.isStreaming {
                    Button {
                        ai.stopStreaming()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Color.red.opacity(0.85), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("停止生成")
                    .accessibilityIdentifier("mac-ai-stop-button")
                } else {
                    let canSend = ai.isActiveProviderReady
                        && (!inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || stagedAttachment != nil)
                    Button {
                        submitCurrentInput()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(canSend ? SharedAITheme.accent : Color.secondary.opacity(0.35), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .help("发送 (Enter)")
                    .accessibilityIdentifier("mac-ai-send-button")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                SharedAIChatStyle.assistantBubbleFill(scheme: scheme, reduceTransparency: reduceTransparency),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        isInputFocused
                            ? SharedAITheme.accent.opacity(0.55)
                            : SharedAIChatStyle.assistantBubbleBorder(scheme: scheme, reduceTransparency: reduceTransparency),
                        lineWidth: isInputFocused ? 1 : 0.75
                    )
            }
            .frame(maxWidth: contentMaxWidth)
        }
        .padding(.horizontal, isContextDrawer ? 12 : 24)
        .padding(.top, 8)
        .padding(.bottom, 14)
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
        let attachment = stagedAttachment
        inputText = ""
        stagedAttachment = nil
        stagedThumbnail = nil
        send(trimmed, attachment: attachment)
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
                visibleMessageLimit = needed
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
        guard let attachment = SharedAIImageCodec.makeAttachment(from: data, caption: caption),
              let thumb = NSImage(data: data) else {
            model.showToast("无法解析该图片格式")
            return
        }
        stagedAttachment = attachment
        stagedThumbnail = thumb
    }
}

// MARK: - Assistant Message Row (Isolated Hot-Channel Observation)

private struct MacAIAssistantMessageRow: View {
    @Bindable var model: AppModel
    let message: AIMessageRecord
    let activeStream: AIActiveStreamState
    let isMultiPersona: Bool
    let isCompact: Bool
    let scheme: ColorScheme
    let reduceTransparency: Bool
    let reduceMotion: Bool
    let copied: Bool
    let onCopy: () -> Void
    let onDelete: () -> Void
    let onRetry: () -> Void
    let onNavigate: (AppRoute) -> Void
    let onPlaySubject: (Subject) -> Void
    let onPreviewSubscriptions: ([AISourceCandidateCardData]) -> Void
    let onRetrySourceKeyword: (String, String) -> Void
    let onRequestSourceSearch: (String) -> Void
    let onApplyReviewDraft: (AIReviewDraftCardData) -> Void

    @State private var isReasoningExpanded = false

    private var isActiveStreamRow: Bool {
        activeStream.messageID == message.id && message.state == .streaming
    }

    private var liveText: String {
        isActiveStreamRow ? activeStream.content : message.visibleText
    }

    private var liveReasoning: String {
        isActiveStreamRow ? activeStream.reasoningContent : (message.reasoningContent ?? "")
    }

    private var liveToolNotes: [String] {
        isActiveStreamRow ? activeStream.toolStatusNotes : message.toolStatusNotes
    }

    private var liveActiveTool: String? {
        isActiveStreamRow ? activeStream.activeToolStatus : nil
    }

    private var showsProcessSection: Bool {
        isActiveStreamRow || !liveReasoning.isEmpty || !liveToolNotes.isEmpty
    }

    private var persona: AIPersona {
        model.ai.persona(for: message.personaID)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            SharedAIAvatar(persona: persona, size: isCompact ? 26 : 30)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 8) {
                if isMultiPersona {
                    Text(persona.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 10) {
                    if showsProcessSection {
                        SharedAIProcessSection(
                            reasoning: liveReasoning,
                            toolStatusNotes: liveToolNotes,
                            activeToolStatus: liveActiveTool,
                            isStreaming: isActiveStreamRow,
                            hasVisibleReply: !liveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                            isExpanded: $isReasoningExpanded,
                            scheme: scheme,
                            reduceMotion: reduceMotion
                        )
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
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(
                    SharedAIChatStyle.assistantBubbleFill(scheme: scheme, reduceTransparency: reduceTransparency),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(
                            SharedAIChatStyle.assistantBubbleBorder(scheme: scheme, reduceTransparency: reduceTransparency),
                            lineWidth: 0.65
                        )
                }
                .contextMenu {
                    if !liveText.isEmpty {
                        Button(action: onCopy) {
                            Label(copied ? "已复制" : "复制回复", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                    }
                    Button(role: .destructive, action: onDelete) {
                        Label("删除消息", systemImage: "trash")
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
#endif
