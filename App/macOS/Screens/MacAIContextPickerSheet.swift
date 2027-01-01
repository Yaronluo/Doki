#if os(macOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

/// Spotlight / Muse-styled macOS sheet allowing the user to manually attach,
/// switch, or clear an anime subject, animation studio, or today's broadcast
/// schedule as AI chat context — with built-in AI aggregate semantic search.
struct MacAIContextPickerSheet: View {
    @Bindable var model: AppModel
    let currentContext: AIPageContext?
    let onSelect: (AIPageContext) -> Void
    let onClear: () -> Void
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    @State private var searchText = ""
    @State private var searchTrigger = 0
    @State private var immediateSearchRequested = false
    @State private var lastSearchedQuery = ""
    @State private var useAISearch = true
    @State private var searchResult = AppModel.AIContextPickerSearchResult(subjects: [], studios: [], error: nil)
    @State private var aiOutcome = AIContextAISearchOutcome(items: [])
    @State private var isSearchingLiteral = false
    @State private var isSearchingAI = false
    @FocusState private var isSearchFocused: Bool

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canUseAISearch: Bool {
        model.ai.isActiveProviderReady || model.usesFixtures || model.ai.searchExpanderOverride != nil
    }

    private var quickSubjects: [Subject] {
        model.aiContextQuickSubjects(limit: 12)
    }

    private var quickStudios: [DiscoveryStudio] {
        model.aiContextQuickStudios(limit: 12)
    }

    private var todayBroadcastContext: AIPageContext {
        model.aiTodayBroadcastContext()
    }

    private var surfaceFill: Color {
        if scheme == .dark {
            return Color.white.opacity(reduceTransparency ? 0.08 : 0.06)
        }
        return Color.white.opacity(reduceTransparency ? 1.0 : 0.92)
    }

    private var surfaceBorder: Color {
        Color.primary.opacity(scheme == .dark ? 0.12 : 0.08)
    }

    var body: some View {
        ZStack {
            sheetBackdrop

            VStack(spacing: 0) {
                headerAndSearch
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 12)

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let currentContext {
                            activeContextStrip(currentContext)
                        }

                        if !trimmedSearch.isEmpty {
                            searchResultsContent
                        } else {
                            browseQuickContent
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 22)
                }
                .scrollIndicators(.hidden)
            }
        }
        .frame(minWidth: 540, idealWidth: 580, minHeight: 520, idealHeight: 620)
        .onAppear {
            isSearchFocused = true
        }
        .task(id: "\(searchText)|\(searchTrigger)|\(useAISearch)") {
            let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                immediateSearchRequested = false
                searchResult = .init(subjects: [], studios: [], error: nil)
                aiOutcome = AIContextAISearchOutcome(items: [])
                lastSearchedQuery = ""
                isSearchingLiteral = false
                isSearchingAI = false
                return
            }

            let forceRefresh = immediateSearchRequested
            if immediateSearchRequested {
                immediateSearchRequested = false
            } else {
                try? await Task.sleep(for: .milliseconds(260))
            }
            guard !Task.isCancelled else { return }

            let shouldRunAI = useAISearch && canUseAISearch
            isSearchingLiteral = true
            isSearchingAI = shouldRunAI
            if !shouldRunAI {
                aiOutcome = AIContextAISearchOutcome(items: [])
            }

            async let literalTask: Void = {
                let res = await model.searchAIContextTargets(query: trimmed, limit: 12)
                guard !Task.isCancelled else { return }
                searchResult = res
                lastSearchedQuery = trimmed
                isSearchingLiteral = false
            }()

            async let aiTask: Void = {
                guard shouldRunAI else { return }
                let outcome = await model.searchAIContextWithAI(query: trimmed, force: forceRefresh)
                guard !Task.isCancelled else { return }
                aiOutcome = outcome
                isSearchingAI = false
            }()

            _ = await (literalTask, aiTask)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-ai-context-picker-sheet")
    }

    // MARK: - Backdrop

    private var sheetBackdrop: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            RadialGradient(
                colors: [
                    MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.10 : 0.065),
                    Color.clear
                ],
                center: UnitPoint(x: 0.5, y: 0.0),
                startRadius: 10,
                endRadius: 340
            )
        }
        .ignoresSafeArea()
    }

    // MARK: - Header & Spotlight Pill Search

    private var headerAndSearch: some View {
        VStack(spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("关联上下文")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.primary)
                    Text("选一部作品、厂牌或今日放送，支持直接用 AI 联想搜地名与台词")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 12)

                MacAIHoverCircleButton(
                    systemImage: "xmark",
                    iconSize: 11,
                    iconWeight: .semibold,
                    diameter: 28,
                    helpText: "关闭 (Esc)"
                ) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("mac-ai-context-picker-close")
            }

            HStack(spacing: 9) {
                Image(systemName: useAISearch && canUseAISearch ? "sparkles" : "magnifyingglass")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(
                        useAISearch && canUseAISearch
                            ? MacDesignTokens.accent(for: scheme)
                            : .secondary
                    )
                    .frame(width: 18)

                TextField(
                    useAISearch && canUseAISearch
                        ? "搜索作品、厂牌、取景地或台词（如 小豆岛、京阿尼）"
                        : "搜索番剧或动画厂牌（如 孤独摇滚、京阿尼）",
                    text: $searchText
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .focused($isSearchFocused)
                .onSubmit {
                    immediateSearchRequested = true
                    searchTrigger += 1
                }
                .accessibilityIdentifier("mac-ai-context-search-field")

                if isSearchingLiteral || isSearchingAI {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                } else if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help("清空搜索")
                }

                if canUseAISearch {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                            useAISearch.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10, weight: .semibold))
                            Text("AI 联想")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(
                            useAISearch
                                ? MacDesignTokens.accent(for: scheme)
                                : .secondary
                        )
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous).fill(
                                useAISearch
                                    ? MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.22 : 0.12)
                                    : Color.primary.opacity(scheme == .dark ? 0.08 : 0.05)
                            )
                        )
                        .overlay {
                            Capsule(style: .continuous).strokeBorder(
                                useAISearch
                                    ? MacDesignTokens.accent(for: scheme).opacity(0.32)
                                    : Color.clear,
                                lineWidth: 0.75
                            )
                        }
                    }
                    .buttonStyle(.plain)
                    .help(useAISearch ? "已开启 AI 聚合语义搜索（点击切换）" : "点击开启 AI 聚合语义搜索")
                    .accessibilityIdentifier("mac-ai-context-ai-search-toggle")
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 9)
            .background(
                MacAIStyle.floatingPillFill(for: scheme, reduceTransparency: reduceTransparency),
                in: Capsule(style: .continuous)
            )
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        MacAIStyle.floatingPillBorder(for: scheme, focused: isSearchFocused),
                        lineWidth: isSearchFocused ? 1.0 : 0.75
                    )
            }
            .shadow(
                color: MacAIStyle.floatingPillShadow(for: scheme, focused: isSearchFocused),
                radius: isSearchFocused ? 14 : 8,
                y: 2
            )
        }
    }

    // MARK: - Active Context Pill

    private func activeContextStrip(_ ctx: AIPageContext) -> some View {
        let linkedSubject: Subject? = {
            if case .subject(let subjectID, _, _, _, _, _, _, _, _) = ctx {
                return model.subject(id: subjectID)
            }
            return nil
        }()

        return HStack(spacing: 10) {
            if let linkedSubject {
                DokiArtworkView(
                    assetName: linkedSubject.posterAsset,
                    title: linkedSubject.title,
                    accentHex: linkedSubject.accentHex,
                    contentMode: .fill,
                    remoteURL: linkedSubject.preferredCardPosterURL,
                    pixelLimit: 120,
                    placeholderStyle: .poster
                )
                .frame(width: 24, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            } else {
                Image(systemName: "link")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacDesignTokens.accent(for: scheme))
                    .frame(width: 28, height: 28)
                    .background(
                        MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.20 : 0.11),
                        in: Circle()
                    )
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text("当前已关联")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(MacDesignTokens.accent(for: scheme))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.22 : 0.11),
                            in: Capsule()
                        )
                    Text(contextDisplayTitle(ctx))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                if let sub = ctx.badgeSubtitle(allowingProgress: model.ai.allowProgressContext) {
                    Text(sub)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Button(role: .destructive, action: onClear) {
                Label("解除", systemImage: "xmark")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("mac-ai-context-picker-clear")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(surfaceFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(MacDesignTokens.accent(for: scheme).opacity(0.28), lineWidth: 0.8)
        }
    }

    // MARK: - Browse Quick Content (Visual Poster Rail + Broadcast + Studios)

    @ViewBuilder
    private var browseQuickContent: some View {
        if !quickSubjects.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(title: "在看与常看", subtitle: "点击海报直接关联")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(quickSubjects) { subject in
                            MacAIContextPosterCard(
                                subject: subject,
                                watchedCount: model.aiWatchedEpisodeCount(for: subject.id),
                                isSelected: isSubjectSelected(subject.id),
                                scheme: scheme,
                                onTap: { onSelect(model.aiPageContext(for: subject)) }
                            )
                            .accessibilityIdentifier("mac-ai-context-pick-subject-\(subject.id)")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }

        VStack(alignment: .leading, spacing: 9) {
            sectionHeader(title: "今日放送", subtitle: nil)
            broadcastQuickCard
        }

        VStack(alignment: .leading, spacing: 9) {
            sectionHeader(title: "热门动画厂牌", subtitle: nil)
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 158, maximum: 220), spacing: 8)],
                spacing: 8
            ) {
                ForEach(quickStudios) { studio in
                    MacAIContextStudioChip(
                        name: studio.name,
                        subtitle: studio.englishName,
                        imageURL: CuratedStudioLogo.url(for: studio.id),
                        accentHex: studio.accentHex,
                        isSelected: isStudioSelected(curatedID: studio.id, personID: studio.bangumiPersonID),
                        scheme: scheme,
                        reduceTransparency: reduceTransparency,
                        onTap: { onSelect(model.aiPageContext(for: studio)) }
                    )
                    .accessibilityIdentifier("mac-ai-context-pick-studio-\(studio.id)")
                }
            }
        }
    }

    private var broadcastQuickCard: some View {
        let broadcastCtx = todayBroadcastContext
        let isSelected: Bool = {
            if case .broadcast = currentContext { return true }
            return false
        }()

        return Button {
            onSelect(broadcastCtx)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    MacDesignTokens.accent(for: scheme),
                                    Color(dokiHex: "FF7AA8")
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 36, height: 36)
                .shadow(color: MacDesignTokens.accent(for: scheme).opacity(0.25), radius: 5, y: 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text(broadcastCtx.badgeTitle(allowingProgress: model.ai.allowProgressContext))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    if let sub = broadcastCtx.badgeSubtitle(allowingProgress: model.ai.allowProgressContext) {
                        Text(sub)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(MacDesignTokens.accent(for: scheme))
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(surfaceFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isSelected ? MacDesignTokens.accent(for: scheme).opacity(0.45) : surfaceBorder,
                        lineWidth: isSelected ? 1.0 : 0.75
                    )
            }
            .shadow(color: Color.black.opacity(scheme == .dark ? 0.16 : 0.04), radius: 6, y: 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.99, pressedOpacity: 0.96))
        .accessibilityIdentifier("mac-ai-context-pick-broadcast")
    }

    // MARK: - Search Results (AI Aggregate + Literal)

    @ViewBuilder
    private var searchResultsContent: some View {
        if useAISearch && canUseAISearch {
            aiAggregateSearchSection
        }

        if let error = searchResult.error,
           searchResult.subjects.isEmpty,
           searchResult.studios.isEmpty,
           aiOutcome.items.isEmpty,
           !isSearchingAI {
            emptyOrErrorCard(text: error, showRetry: true)
        } else if !isSearchingLiteral && !isSearchingAI
                    && lastSearchedQuery == trimmedSearch
                    && searchResult.subjects.isEmpty
                    && searchResult.studios.isEmpty
                    && aiOutcome.items.isEmpty {
            emptyOrErrorCard(
                text: "未找到与「\(trimmedSearch)」匹配的作品或厂牌，换个关键词或原名试试。",
                showRetry: false
            )
        } else {
            if !searchResult.subjects.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    sectionHeader(title: "动画作品", subtitle: "\(searchResult.subjects.count) 部")
                    VStack(spacing: 0) {
                        ForEach(Array(searchResult.subjects.enumerated()), id: \.element.id) { idx, subject in
                            searchSubjectRow(subject, reason: nil)
                            if idx < searchResult.subjects.count - 1 {
                                Divider()
                                    .opacity(0.45)
                                    .padding(.leading, 62)
                            }
                        }
                    }
                    .background(surfaceFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(surfaceBorder, lineWidth: 0.75)
                    }
                }
            }

            if !searchResult.studios.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    sectionHeader(title: "动画厂牌", subtitle: nil)
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 168, maximum: 260), spacing: 8)],
                        spacing: 8
                    ) {
                        ForEach(searchResult.studios) { entity in
                            MacAIContextStudioChip(
                                name: entity.displayName,
                                subtitle: entity.subtitle,
                                imageURL: entity.imageURL,
                                accentHex: entity.accentHex,
                                isSelected: isStudioSelected(curatedID: entity.curatedStudioID, personID: entity.bangumiID),
                                scheme: scheme,
                                reduceTransparency: reduceTransparency,
                                onTap: { onSelect(model.aiPageContext(forStudioEntity: entity)) }
                            )
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var aiAggregateSearchSection: some View {
        let accent = MacDesignTokens.accent(for: scheme)
        if isSearchingAI && aiOutcome.items.isEmpty {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.78)
                Image(systemName: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                Text("AI 正在语义联想「\(trimmedSearch)」并核验目录…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                accent.opacity(scheme == .dark ? 0.12 : 0.06),
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(accent.opacity(0.22), lineWidth: 0.75)
            }
        } else if !aiOutcome.items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                    Text("AI 联想推荐")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    if let summary = aiOutcome.summary, !summary.isEmpty {
                        Text("· \(summary)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if isSearchingAI {
                        ProgressView().controlSize(.mini)
                    }
                }

                VStack(spacing: 0) {
                    ForEach(Array(aiOutcome.items.enumerated()), id: \.element.id) { idx, item in
                        switch item.payload {
                        case .subject(let subject):
                            searchSubjectRow(subject, reason: item.reason)
                        case .entity(let entity):
                            searchStudioRow(entity, reason: item.reason)
                        }
                        if idx < aiOutcome.items.count - 1 {
                            Divider()
                                .opacity(0.42)
                                .padding(.leading, 62)
                        }
                    }
                }
                .background(surfaceFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(accent.opacity(scheme == .dark ? 0.30 : 0.22), lineWidth: 0.85)
                }
                .shadow(color: accent.opacity(scheme == .dark ? 0.08 : 0.05), radius: 10, y: 3)
            }
            .accessibilityIdentifier("mac-ai-context-ai-results")
        } else if let err = aiOutcome.error, !err.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 6)
                Button("重试") {
                    immediateSearchRequested = true
                    searchTrigger += 1
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(surfaceFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(surfaceBorder, lineWidth: 0.7)
            }
        }
    }

    // MARK: - Compact Search Rows (No Redundant Pill Clutter)

    private func searchSubjectRow(_ subject: Subject, reason: String?) -> some View {
        let selected = isSubjectSelected(subject.id)
        let metaText: String = {
            var parts: [String] = []
            if subject.year > 0 { parts.append("\(subject.year)") }
            if let rating = subject.rating { parts.append(String(format: "★ %.1f", rating)) }
            if subject.totalEpisodes > 0 { parts.append("共 \(subject.totalEpisodes) 话") }
            let watched = model.aiWatchedEpisodeCount(for: subject.id)
            if watched > 0 { parts.append("已看 \(watched) 话") }
            return parts.joined(separator: " · ")
        }()

        return MacAIContextInteractiveRow(isSelected: selected, scheme: scheme) {
            onSelect(model.aiPageContext(for: subject))
        } content: {
            HStack(spacing: 12) {
                DokiArtworkView(
                    assetName: subject.posterAsset,
                    title: subject.title,
                    accentHex: subject.accentHex,
                    contentMode: .fill,
                    remoteURL: subject.preferredCardPosterURL,
                    pixelLimit: 120,
                    placeholderStyle: .poster
                )
                .frame(width: 36, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(subject.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !metaText.isEmpty {
                        Text(metaText)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let reason, !reason.isEmpty {
                        Text(reason)
                            .font(.system(size: 11))
                            .foregroundStyle(MacDesignTokens.accent(for: scheme).opacity(0.92))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(MacDesignTokens.accent(for: scheme))
                } else {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .accessibilityIdentifier("mac-ai-context-pick-subject-\(subject.id)")
    }

    private func searchStudioRow(_ entity: SearchEntityResult, reason: String?) -> some View {
        let selected = isStudioSelected(curatedID: entity.curatedStudioID, personID: entity.bangumiID)
        return MacAIContextInteractiveRow(isSelected: selected, scheme: scheme) {
            onSelect(model.aiPageContext(forStudioEntity: entity))
        } content: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            entity.imageURL != nil
                                ? Color.white.opacity(scheme == .dark ? 0.90 : 0.96)
                                : MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.16 : 0.09)
                        )
                    if let imageURL = entity.imageURL {
                        DokiArtworkView(
                            assetName: nil,
                            title: entity.displayName,
                            accentHex: entity.accentHex ?? "EC4899",
                            contentMode: .fit,
                            remoteURL: imageURL,
                            pixelLimit: 120,
                            placeholderStyle: .poster
                        )
                        .padding(4)
                    } else {
                        Image(systemName: "building.2.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(MacDesignTokens.accent(for: scheme))
                    }
                }
                .frame(width: 36, height: 36)
                .overlay {
                    if entity.imageURL != nil {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(entity.displayName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text("厂牌")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05), in: Capsule())
                    }
                    if let reason, !reason.isEmpty {
                        Text(reason)
                            .font(.system(size: 11))
                            .foregroundStyle(MacDesignTokens.accent(for: scheme).opacity(0.92))
                            .lineLimit(1)
                    } else if !entity.subtitle.isEmpty {
                        Text(entity.subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(MacDesignTokens.accent(for: scheme))
                } else {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
    }

    private func emptyOrErrorCard(text: String, showRetry: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
            if showRetry {
                Button("重试") {
                    immediateSearchRequested = true
                    searchTrigger += 1
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surfaceFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(surfaceBorder, lineWidth: 0.75)
        }
    }

    // MARK: - Helpers

    private func sectionHeader(title: String, subtitle: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.secondary)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
    }

    private func contextDisplayTitle(_ ctx: AIPageContext) -> String {
        switch ctx {
        case .subject(_, let title, _, _, _, _, _, _, _): return title
        case .studio(_, _, let name, _): return name
        case .credit(_, _, let name, _, _): return name
        case .broadcast(_, let dateLabel, _): return "\(dateLabel)放送日程"
        case .player(_, let subjectTitle, _, let episodeLabel, _, _, _):
            return "\(subjectTitle) · \(episodeLabel)"
        }
    }

    private func isSubjectSelected(_ subjectID: String) -> Bool {
        if case .subject(let id, _, _, _, _, _, _, _, _) = currentContext {
            return id == subjectID
        }
        return false
    }

    private func isStudioSelected(curatedID: String?, personID: Int?) -> Bool {
        guard case .studio(let activeCurated, let activePerson, _, _) = currentContext else { return false }
        if let curatedID, let activeCurated, curatedID == activeCurated { return true }
        if let personID, let activePerson, personID > 0, personID == activePerson { return true }
        return false
    }
}

// MARK: - Subviews

private struct MacAIContextPosterCard: View {
    let subject: Subject
    let watchedCount: Int
    let isSelected: Bool
    let scheme: ColorScheme
    let onTap: () -> Void

    @State private var isHovering = false

    private var badgeText: String? {
        if watchedCount > 0 && subject.totalEpisodes > 0 {
            return "\(watchedCount)/\(subject.totalEpisodes)话"
        }
        if watchedCount > 0 {
            return "已看\(watchedCount)话"
        }
        if let rating = subject.rating {
            return String(format: "★ %.1f", rating)
        }
        return nil
    }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    DokiArtworkView(
                        assetName: subject.posterAsset,
                        title: subject.title,
                        accentHex: subject.accentHex,
                        contentMode: .fill,
                        remoteURL: subject.preferredCardPosterURL,
                        pixelLimit: 240,
                        placeholderStyle: .poster
                    )
                    .frame(width: 92, height: 130)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                isSelected
                                    ? MacDesignTokens.accent(for: scheme)
                                    : Color.primary.opacity(isHovering ? 0.18 : 0.08),
                                lineWidth: isSelected ? 2.0 : 0.6
                            )
                    }
                    .shadow(
                        color: Color.black.opacity(scheme == .dark ? 0.34 : (isHovering ? 0.16 : 0.10)),
                        radius: isHovering ? 10 : 6,
                        y: isHovering ? 4 : 2
                    )

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white, MacDesignTokens.accent(for: scheme))
                            .padding(5)
                    } else if let badgeText {
                        Text(badgeText)
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(.black.opacity(0.62), in: Capsule())
                            .padding(5)
                    }
                }
                .scaleEffect(isHovering ? 1.025 : 1.0)

                Text(subject.title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? MacDesignTokens.accent(for: scheme) : .primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: 92, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
    }
}

private struct MacAIContextStudioChip: View {
    let name: String
    let subtitle: String
    let imageURL: URL?
    let accentHex: String?
    let isSelected: Bool
    let scheme: ColorScheme
    let reduceTransparency: Bool
    let onTap: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            imageURL != nil
                                ? Color.white.opacity(scheme == .dark ? 0.90 : 0.96)
                                : (accentHex.map { Color(dokiHex: $0) } ?? MacDesignTokens.accent(for: scheme))
                                    .opacity(scheme == .dark ? 0.18 : 0.10)
                        )
                    if let imageURL {
                        DokiArtworkView(
                            assetName: nil,
                            title: name,
                            accentHex: accentHex ?? "EC4899",
                            contentMode: .fit,
                            remoteURL: imageURL,
                            pixelLimit: 120,
                            placeholderStyle: .poster
                        )
                        .padding(4)
                    } else {
                        Image(systemName: "building.2.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MacDesignTokens.accent(for: scheme))
                    }
                }
                .frame(width: 30, height: 30)
                .overlay {
                    if imageURL != nil {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    }
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(MacDesignTokens.accent(for: scheme))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                MacAIStyle.cardFill(for: scheme, hovering: isHovering, reduceTransparency: reduceTransparency),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? MacDesignTokens.accent(for: scheme).opacity(0.45)
                            : Color.primary.opacity(scheme == .dark ? (isHovering ? 0.16 : 0.10) : (isHovering ? 0.12 : 0.07)),
                        lineWidth: isSelected ? 1.0 : 0.7
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovering = hovering
            }
        }
    }
}

private struct MacAIContextInteractiveRow<Content: View>: View {
    let isSelected: Bool
    let scheme: ColorScheme
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    isSelected
                        ? MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.14 : 0.07)
                        : (isHovering ? Color.primary.opacity(scheme == .dark ? 0.06 : 0.035) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}
#endif
