import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Standalone macOS browse screen for a Bangumi tag (`AppRoute.tagBrowse`).
/// Pushes onto the active tab's NavigationStack so Back returns cleanly to the
/// originating subject detail or Discover view without mutating Catalog filters.
struct MacTagBrowseView: View {
    @Bindable var model: AppModel
    let tag: String

    @AppStorage("doki.mac.tagBrowse.listMode") private var listMode = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    @State private var browser: TagBrowseModel?
    @State private var measuredWidth: CGFloat = 1000

    private var layoutMetrics: (columns: Int, width: CGFloat, height: CGFloat) {
        MacCatalogLogic.cardSize(for: measuredWidth)
    }

    var body: some View {
        let metrics = layoutMetrics
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if let browser {
                    let displayed = browser.displayedSubjects
                    heroHeader(browser)
                    refinementBar(browser)

                    if displayed.isEmpty {
                        emptyOrLoadingView(browser, metrics: metrics)
                    } else if listMode {
                        let listCols = MacCatalogLogic.listColumns(for: measuredWidth)
                        let subjects = GridRowAlignment.visibleItems(
                            displayed,
                            columns: listCols,
                            hasMore: browser.hasMore
                        )
                        let rows = MacGridRows.chunk(subjects, columns: listCols)
                        let nearEndIDs = GridRowAlignment.nearEndIDs(in: subjects, columns: listCols, preloadRows: 2)
                        ForEach(rows) { row in
                            HStack(alignment: .top, spacing: 16) {
                                ForEach(row.items) { subject in
                                    MacCatalogRichCard(
                                        subject: subject,
                                        model: model,
                                        followBadgeTitle: followTitle(for: subject),
                                        synopsis: MacCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: subject))
                                    )
                                }
                                if row.items.count < listCols {
                                    ForEach(0..<(listCols - row.items.count), id: \.self) { _ in
                                        Color.clear.frame(maxWidth: .infinity)
                                    }
                                }
                            }
                            .padding(.horizontal, MacDesignTokens.horizontalInset)
                            .onAppear {
                                if let last = row.items.last, nearEndIDs.contains(last.id) {
                                    browser.nearing(last.id, columns: listCols)
                                }
                            }
                        }
                    } else {
                        let subjects = GridRowAlignment.visibleItems(
                            displayed,
                            columns: metrics.columns,
                            hasMore: browser.hasMore
                        )
                        let rows = MacGridRows.chunk(subjects, columns: metrics.columns)
                        let nearEndIDs = GridRowAlignment.nearEndIDs(in: subjects, columns: metrics.columns, preloadRows: 2)
                        ForEach(rows) { row in
                            HStack(alignment: .top, spacing: 18) {
                                ForEach(row.items) { subject in
                                    MacPosterCard(
                                        subject: subject,
                                        width: metrics.width,
                                        height: metrics.height,
                                        model: model,
                                        subtitle: subjectSubtitle(subject),
                                        isFollowed: isFollowed(subject)
                                    )
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, MacDesignTokens.horizontalInset)
                            .padding(.bottom, 4)
                            .onAppear {
                                if let last = row.items.last, nearEndIDs.contains(last.id) {
                                    browser.nearing(last.id, columns: metrics.columns)
                                }
                            }
                        }
                    }

                    if browser.isLoading && !displayed.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            if listMode {
                                MacRichCardSkeletonRow(columns: MacCatalogLogic.listColumns(for: measuredWidth))
                            } else {
                                MacPosterSkeletonRow(
                                    columns: metrics.columns,
                                    cardWidth: metrics.width,
                                    cardHeight: metrics.height
                                )
                            }
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("正在加载更多…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                        }
                        .padding(.horizontal, MacDesignTokens.horizontalInset)
                    } else if let error = browser.error, !displayed.isEmpty {
                        HStack(spacing: 10) {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("重试") { Task { await browser.loadMore() } }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                } else {
                    MacPosterSkeletonRow(
                        columns: metrics.columns,
                        cardWidth: metrics.width,
                        cardHeight: metrics.height
                    )
                    .padding(.horizontal, MacDesignTokens.horizontalInset)
                    .padding(.top, 28)
                }
            }
            .padding(.top, 20)
            .padding(.bottom, 44)
        }
        .macPreserveScrollOffset()
        .dokiScrollActivity()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if width > 100, abs(width - measuredWidth) > 1 {
                measuredWidth = width
            }
        }
        .background {
            MacAmbientHeaderBackdrop(
                subject: browser?.displayedSubjects.first,
                bloomHeight: 300,
                lightStrength: 0.22,
                darkStrength: 0.44
            )
        }
        .macPageChrome(.standard(title: "# \(tag)"))
        .toolbar {
            if let browser {
                ToolbarItemGroup(placement: .primaryAction) {
                    Picker("排序", selection: Binding(
                        get: { browser.sort },
                        set: { next in Task { await browser.setSort(next) } }
                    )) {
                        ForEach(TagBrowseModel.Sort.allCases) { sort in
                            Text(sort.title).tag(sort)
                        }
                    }
                    .accessibilityIdentifier("tag-browse-sort")

                    Toggle(isOn: Binding(
                        get: { browser.hideFollowed },
                        set: { browser.hideFollowed = $0 }
                    )) {
                        Label("隐藏已追", systemImage: browser.hideFollowed ? "eye.slash.fill" : "eye.slash")
                    }
                    .accessibilityIdentifier("tag-browse-hide-followed")

                    Picker("视图", selection: $listMode) {
                        Label("海报墙", systemImage: "square.grid.2x2").tag(false)
                        Label("列表", systemImage: "list.bullet.rectangle").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 92)

                    Menu {
                        Button {
                            browser.openInCatalog()
                        } label: {
                            Label("在番剧库中高级筛选…", systemImage: "slider.horizontal.3")
                        }
                        if browser.hasActiveRefinements {
                            Divider()
                            Button("重置全部筛选") {
                                Task { await browser.resetRefinements() }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .help("更多选项")
                    .accessibilityIdentifier("tag-browse-more-menu")
                }
            }
        }
        .accessibilityIdentifier("tag-browse-root")
        .task(id: "\(tag)|\(model.catalogReadIdentity)") {
            let trimmedTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            let current: TagBrowseModel
            if let existing = browser,
               existing.primaryTag == trimmedTag,
               existing.readIdentity == model.catalogReadIdentity {
                current = existing
            } else {
                current = TagBrowseModel(app: model, tag: tag)
                browser = current
            }
            await current.loadInitialIfNeeded()
        }
    }

    private func heroHeader(_ browser: TagBrowseModel) -> some View {
        HStack(alignment: .bottom, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("#")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(MacDesignTokens.accent(for: scheme))
                    Text(browser.primaryTag)
                        .font(.system(size: 30, weight: .bold))
                        .tracking(-0.5)
                        .lineLimit(2)
                }
                Text(browser.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            if let badge = browser.countBadgeText {
                Text(badge)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(
                        MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().strokeBorder(MacDesignTokens.hairline(for: scheme), lineWidth: 0.75)
                    )
                    .accessibilityIdentifier("tag-browse-count")
            }
        }
        .padding(.horizontal, MacDesignTokens.horizontalInset)
    }

    private func refinementBar(_ browser: TagBrowseModel) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Toggle(
                        "全部形式",
                        isOn: Binding(
                            get: { browser.form == nil },
                            set: { _ in Task { await browser.setForm(nil) } }
                        )
                    )
                    Divider()
                    ForEach(CatalogLibraryForm.allCases, id: \.self) { form in
                        Toggle(
                            form.title,
                            isOn: Binding(
                                get: { browser.form == form },
                                set: { _ in Task { await browser.setForm(form) } }
                            )
                        )
                    }
                } label: {
                    let active = browser.form != nil
                    HStack(spacing: 5) {
                        Text(browser.form.map { "形式：\($0.title)" } ?? "形式")
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .opacity(0.75)
                    }
                    .foregroundStyle(active ? MacDesignTokens.ctaText(for: scheme) : .primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        active
                            ? MacDesignTokens.ctaFill(for: scheme)
                            : MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            active ? Color.clear : MacDesignTokens.hairline(for: scheme),
                            lineWidth: 0.75
                        )
                    )
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityIdentifier("tag-browse-form-menu")

                if !browser.relatedTags.isEmpty {
                    Divider()
                        .frame(height: 16)
                        .padding(.horizontal, 2)

                    ForEach(browser.relatedTags, id: \.self) { related in
                        let selected = browser.secondaryTags.contains(related)
                        MacTagRefinementChip(
                            title: related,
                            selected: selected,
                            reduceTransparency: reduceTransparency,
                            reduceMotion: reduceMotion
                        ) {
                            Task { await browser.toggleSecondaryTag(related) }
                        }
                        .contextMenu {
                            Button {
                                Task { await browser.toggleSecondaryTag(related) }
                            } label: {
                                Label(
                                    selected ? "取消叠加「#\(related)」" : "叠加筛选「#\(related)」",
                                    systemImage: selected ? "minus.circle" : "plus.circle"
                                )
                            }
                            Button {
                                model.openTagSearch(related)
                            } label: {
                                Label("单独浏览「#\(related)」", systemImage: "arrow.right.circle")
                            }
                        }
                        .accessibilityIdentifier("tag-browse-related-\(related)")
                    }
                }

                if browser.hasActiveRefinements {
                    Button {
                        Task { await browser.resetRefinements() }
                    } label: {
                        Label("重置", systemImage: "arrow.counterclockwise")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
                    .accessibilityIdentifier("tag-browse-reset")
                }
            }
            .padding(.horizontal, MacDesignTokens.horizontalInset)
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private func emptyOrLoadingView(
        _ browser: TagBrowseModel,
        metrics: (columns: Int, width: CGFloat, height: CGFloat)
    ) -> some View {
        if browser.isLoading {
            VStack(alignment: .leading, spacing: 18) {
                if listMode {
                    MacRichCardSkeletonRow(columns: MacCatalogLogic.listColumns(for: measuredWidth))
                    MacRichCardSkeletonRow(columns: MacCatalogLogic.listColumns(for: measuredWidth))
                } else {
                    MacPosterSkeletonRow(columns: metrics.columns, cardWidth: metrics.width, cardHeight: metrics.height)
                    MacPosterSkeletonRow(columns: metrics.columns, cardWidth: metrics.width, cardHeight: metrics.height)
                }
            }
            .padding(.horizontal, MacDesignTokens.horizontalInset)
        } else {
            VStack(spacing: 14) {
                SharedBrowseStateView(
                    isLoading: false,
                    error: browser.error,
                    isEmpty: true,
                    emptyTitle: emptyTitle(browser),
                    emptySystemImage: "tag",
                    emptyDescription: emptyDescription(browser),
                    retry: { Task { await browser.reload() } }
                )
                if browser.error == nil && browser.hasActiveRefinements {
                    Button("重置筛选条件") {
                        Task { await browser.resetRefinements() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                }
            }
            .padding(.horizontal, MacDesignTokens.horizontalInset)
        }
    }

    private func emptyTitle(_ browser: TagBrowseModel) -> String {
        if browser.hideFollowed && !browser.rawSubjects.isEmpty {
            return "已隐藏全部已追作品"
        }
        if !browser.secondaryTags.isEmpty || browser.form != nil {
            return "当前组合暂无匹配作品"
        }
        return "暂无「\(browser.primaryTag)」相关作品"
    }

    private func emptyDescription(_ browser: TagBrowseModel) -> String {
        if browser.hideFollowed && !browser.rawSubjects.isEmpty {
            return "取消“隐藏已追”筛选即可恢复完整列表。"
        }
        if !browser.secondaryTags.isEmpty || browser.form != nil {
            return "试试减少叠加标签或切换形式条件。"
        }
        return "可以稍后重试，或前往番剧库切换其他筛选条件。"
    }

    private func subjectSubtitle(_ subject: Subject) -> String? {
        let secondaryTag = subject.genres.first(where: { !tag.isEmpty && $0 != tag })
        if subject.year > 0, let secondaryTag {
            return "\(subject.year) · \(secondaryTag)"
        }
        if subject.year > 0 { return String(subject.year) }
        return secondaryTag
    }

    private func isFollowed(_ subject: Subject) -> Bool {
        if model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id) {
            return model.resolvedFollowState(for: subject.id) == .watching
        }
        return false
    }

    private func followTitle(for subject: Subject) -> String? {
        guard model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id) else {
            return nil
        }
        return model.resolvedFollowState(for: subject.id).title
    }
}

private struct MacTagRefinementChip: View {
    let title: String
    let selected: Bool
    let reduceTransparency: Bool
    let reduceMotion: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: selected ? "xmark" : "plus")
                    .font(.system(size: 9, weight: .bold))
                    .opacity(selected ? 0.9 : 0.65)
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(selected ? MacDesignTokens.ctaText(for: scheme) : .primary.opacity(hovering ? 1 : 0.86))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                selected
                    ? MacDesignTokens.ctaFill(for: scheme)
                    : (hovering
                        ? Color.primary.opacity(scheme == .dark ? 0.16 : 0.09)
                        : MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency)),
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    selected ? Color.clear : MacDesignTokens.hairline(for: scheme, hovering: hovering),
                    lineWidth: 0.75
                )
            )
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
        .onHover { inside in
            if reduceMotion {
                hovering = inside
            } else {
                withAnimation(MacMotion.micro) {
                    hovering = inside
                }
            }
        }
        .help(selected ? "点击取消「#\(title)」交集筛选（右键可单独浏览）" : "点击叠加「#\(title)」交集筛选（右键可单独浏览）")
    }
}
