#if os(iOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

/// Liquid Glass visual gallery & AI aggregate search sheet allowing iPhone users
/// to manually attach, switch, or clear an anime subject, animation studio, or
/// today's broadcast schedule as AI chat context.
struct IOSAIContextPickerSheet: View {
    @Bindable var model: AppModel
    let currentContext: AIPageContext?
    let onSelect: (AIPageContext) -> Void
    let onClear: () -> Void
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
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
    @State private var selectHaptic = 0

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

    private var cardBackground: Color {
        IOSAICardTone.row(scheme: scheme, reduceTransparency: reduceTransparency)
    }

    private var cardBorder: Color {
        Color.primary.opacity(scheme == .dark ? 0.10 : 0.06)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            searchField

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let currentContext {
                        activeContextStrip(currentContext)
                    }

                    if !trimmedSearch.isEmpty {
                        searchResultsContent
                    } else {
                        browseQuickContent
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .animation(IOSAIMotion.animation(.smooth, reduceMotion: reduceMotion), value: trimmedSearch.isEmpty)
            .sensoryFeedback(.selection, trigger: selectHaptic)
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
        }
        .background(
            IOSAIGlassStage(
                scheme: scheme,
                pureBlack: pureBlack,
                reduceTransparency: reduceTransparency
            )
        )
        .tint(Color.primary)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ios-ai-context-picker-sheet")
    }

    // MARK: - Header & Glass Search Pill

    private var header: some View {
        HStack(spacing: 12) {
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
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
            .accessibilityIdentifier("ios-ai-context-picker-close")

            VStack(alignment: .leading, spacing: 2) {
                Text("关联上下文")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                Text("支持 AI 联想搜地名、台词、作品与厂牌")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: useAISearch && canUseAISearch ? "sparkles" : "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(useAISearch && canUseAISearch ? IOSPalette.accent : .secondary)

            TextField(
                useAISearch && canUseAISearch
                    ? "搜作品、厂牌、取景地或台词"
                    : "搜番剧或动画厂牌",
                text: $searchText
            )
            .font(.callout)
            .textFieldStyle(.plain)
            .submitLabel(.search)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .onSubmit {
                immediateSearchRequested = true
                searchTrigger &+= 1
            }
            .accessibilityIdentifier("ios-ai-context-search-field")

            if isSearchingLiteral || isSearchingAI {
                ProgressView().controlSize(.small)
            } else if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }

            if canUseAISearch {
                Button {
                    withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                        useAISearch.toggle()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10, weight: .semibold))
                        Text("AI 联想")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(useAISearch ? IOSPalette.accent : .secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous).fill(
                            useAISearch
                                ? IOSPalette.accent.opacity(scheme == .dark ? 0.24 : 0.12)
                                : Color.primary.opacity(scheme == .dark ? 0.08 : 0.05)
                        )
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ios-ai-context-ai-search-toggle")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .iosDetailGlassSurface(
            in: Capsule(style: .continuous),
            interactive: false,
            reduceTransparency: reduceTransparency,
            scheme: scheme
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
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
                .frame(width: 26, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: "link")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(IOSPalette.accent)
                    .frame(width: 30, height: 30)
                    .background(IOSPalette.accent.opacity(scheme == .dark ? 0.22 : 0.12), in: Circle())
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text("当前已关联")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(IOSPalette.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(IOSPalette.accent.opacity(scheme == .dark ? 0.22 : 0.12), in: Capsule())
                    Text(contextDisplayTitle(ctx))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                if let sub = ctx.badgeSubtitle(allowingProgress: model.ai.allowProgressContext) {
                    Text(sub)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            Button(role: .destructive) {
                selectHaptic &+= 1
                onClear()
            } label: {
                Text("解除")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(scheme == .dark ? 0.10 : 0.06), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ios-ai-context-picker-clear")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(IOSPalette.accent.opacity(0.30), lineWidth: 0.85)
        }
    }

    // MARK: - Quick Visual Gallery (Poster Rail + Broadcast + Studios)

    @ViewBuilder
    private var browseQuickContent: some View {
        if !quickSubjects.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(title: "在看与常看", subtitle: "点海报直接关联")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(quickSubjects) { subject in
                            posterTile(subject)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)
                }
                .padding(.horizontal, -16)
            }
        }

        VStack(alignment: .leading, spacing: 9) {
            sectionHeader(title: "今日放送", subtitle: nil)
            broadcastQuickCard
        }

        VStack(alignment: .leading, spacing: 9) {
            sectionHeader(title: "热门动画厂牌", subtitle: nil)
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible(), spacing: 9)],
                spacing: 9
            ) {
                ForEach(quickStudios) { studio in
                    studioChipCard(
                        name: studio.name,
                        subtitle: studio.englishName,
                        imageURL: CuratedStudioLogo.url(for: studio.id),
                        accentHex: studio.accentHex,
                        isSelected: isStudioSelected(curatedID: studio.id, personID: studio.bangumiPersonID)
                    ) {
                        selectHaptic &+= 1
                        onSelect(model.aiPageContext(for: studio))
                    }
                    .accessibilityIdentifier("ios-ai-context-pick-studio-\(studio.id)")
                }
            }
        }
    }

    private func posterTile(_ subject: Subject) -> some View {
        let selected = isSubjectSelected(subject.id)
        let watched = model.aiWatchedEpisodeCount(for: subject.id)
        let badgeText: String? = {
            if watched > 0 && subject.totalEpisodes > 0 { return "\(watched)/\(subject.totalEpisodes)话" }
            if watched > 0 { return "已看\(watched)话" }
            if let rating = subject.rating { return String(format: "★ %.1f", rating) }
            return nil
        }()

        return Button {
            selectHaptic &+= 1
            onSelect(model.aiPageContext(for: subject))
        } label: {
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
                    .frame(width: 96, height: 136)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                selected ? IOSPalette.accent : Color.primary.opacity(0.08),
                                lineWidth: selected ? 2.0 : 0.6
                            )
                    }
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.32 : 0.12), radius: 6, y: 2)

                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white, IOSPalette.accent)
                            .padding(6)
                    } else if let badgeText {
                        Text(badgeText)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(.black.opacity(0.62), in: Capsule())
                            .padding(6)
                    }
                }

                Text(subject.title)
                    .font(.caption.weight(selected ? .semibold : .medium))
                    .foregroundStyle(selected ? IOSPalette.accent : .primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: 96, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(IOSAIPressableStyle(pressedScale: 0.96))
        .accessibilityIdentifier("ios-ai-context-pick-subject-\(subject.id)")
    }

    private var broadcastQuickCard: some View {
        let ctx = todayBroadcastContext
        let selected: Bool = {
            if case .broadcast = currentContext { return true }
            return false
        }()

        return Button {
            selectHaptic &+= 1
            onSelect(ctx)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [IOSPalette.accent, Color(dokiHex: "FF7AA8")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "calendar.badge.clock")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 2) {
                    Text(ctx.badgeTitle(allowingProgress: model.ai.allowProgressContext))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let sub = ctx.badgeSubtitle(allowingProgress: model.ai.allowProgressContext) {
                        Text(sub)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 6)

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(IOSPalette.accent)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 11)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(selected ? IOSPalette.accent.opacity(0.45) : cardBorder, lineWidth: selected ? 1.0 : 0.7)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(IOSAIPressableStyle(pressedScale: 0.98))
        .accessibilityIdentifier("ios-ai-context-pick-broadcast")
    }

    private func studioChipCard(
        name: String,
        subtitle: String,
        imageURL: URL?,
        accentHex: String?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            imageURL != nil
                                ? Color.white.opacity(scheme == .dark ? 0.90 : 0.96)
                                : (accentHex.map { Color(dokiHex: $0) } ?? IOSPalette.accent)
                                    .opacity(scheme == .dark ? 0.20 : 0.11)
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
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(IOSPalette.accent)
                    }
                }
                .frame(width: 32, height: 32)
                .overlay {
                    if imageURL != nil {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    }
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 2)

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(IOSPalette.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? IOSPalette.accent.opacity(0.45) : cardBorder, lineWidth: isSelected ? 1.0 : 0.7)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(IOSAIPressableStyle(pressedScale: 0.97))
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
                text: "未找到与「\(trimmedSearch)」匹配的动画作品或厂牌，换个关键词试试。",
                showRetry: false
            )
        } else {
            if !searchResult.subjects.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    sectionHeader(title: "动画作品", subtitle: "\(searchResult.subjects.count) 部")
                    VStack(spacing: 0) {
                        ForEach(Array(searchResult.subjects.enumerated()), id: \.element.id) { index, subject in
                            searchSubjectRow(subject, reason: nil)
                            if index < searchResult.subjects.count - 1 {
                                IOSAIPanelDivider(leadingInset: 62)
                                    .padding(.trailing, 8)
                            }
                        }
                    }
                    .background(cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(cardBorder, lineWidth: 0.7)
                    }
                }
            }

            if !searchResult.studios.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    sectionHeader(title: "动画厂牌", subtitle: nil)
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible(), spacing: 9)],
                        spacing: 9
                    ) {
                        ForEach(searchResult.studios) { entity in
                            studioChipCard(
                                name: entity.displayName,
                                subtitle: entity.subtitle,
                                imageURL: entity.imageURL,
                                accentHex: entity.accentHex,
                                isSelected: isStudioSelected(curatedID: entity.curatedStudioID, personID: entity.bangumiID)
                            ) {
                                selectHaptic &+= 1
                                onSelect(model.aiPageContext(forStudioEntity: entity))
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var aiAggregateSearchSection: some View {
        if isSearchingAI && aiOutcome.items.isEmpty {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Image(systemName: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(IOSPalette.accent)
                Text("AI 正在语义联想「\(trimmedSearch)」并核验目录…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                IOSPalette.accent.opacity(scheme == .dark ? 0.14 : 0.07),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(IOSPalette.accent.opacity(0.24), lineWidth: 0.75)
            }
        } else if !aiOutcome.items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(IOSPalette.accent)
                    Text("AI 联想推荐")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let summary = aiOutcome.summary, !summary.isEmpty {
                        Text("· \(summary)")
                            .font(.caption)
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
                            IOSAIPanelDivider(leadingInset: 62)
                                .padding(.trailing, 8)
                        }
                    }
                }
                .background(cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(IOSPalette.accent.opacity(0.28), lineWidth: 0.85)
                }
            }
            .accessibilityIdentifier("ios-ai-context-ai-results")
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
                    searchTrigger &+= 1
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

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

        return Button {
            selectHaptic &+= 1
            onSelect(model.aiPageContext(for: subject))
        } label: {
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
                .frame(width: 38, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(subject.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !metaText.isEmpty {
                        Text(metaText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let reason, !reason.isEmpty {
                        Text(reason)
                            .font(.caption2)
                            .foregroundStyle(IOSPalette.accent)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(IOSPalette.accent)
                } else {
                    Image(systemName: "plus.circle")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ios-ai-context-pick-subject-\(subject.id)")
    }

    private func searchStudioRow(_ entity: SearchEntityResult, reason: String?) -> some View {
        let selected = isStudioSelected(curatedID: entity.curatedStudioID, personID: entity.bangumiID)
        return Button {
            selectHaptic &+= 1
            onSelect(model.aiPageContext(forStudioEntity: entity))
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            entity.imageURL != nil
                                ? Color.white.opacity(scheme == .dark ? 0.90 : 0.96)
                                : IOSPalette.accent.opacity(scheme == .dark ? 0.18 : 0.10)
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
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(IOSPalette.accent)
                    }
                }
                .frame(width: 38, height: 38)
                .overlay {
                    if entity.imageURL != nil {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(entity.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let reason, !reason.isEmpty {
                        Text(reason)
                            .font(.caption2)
                            .foregroundStyle(IOSPalette.accent)
                            .lineLimit(1)
                    } else if !entity.subtitle.isEmpty {
                        Text(entity.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(IOSPalette.accent)
                } else {
                    Image(systemName: "plus.circle")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func emptyOrErrorCard(text: String, showRetry: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
            if showRetry {
                Button("重试") {
                    immediateSearchRequested = true
                    searchTrigger &+= 1
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Helpers

    private func sectionHeader(title: String, subtitle: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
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
#endif
