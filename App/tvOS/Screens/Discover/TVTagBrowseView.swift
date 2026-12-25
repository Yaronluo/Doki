import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Standalone tvOS browse screen for a Bangumi tag (`AppRoute.tagBrowse`).
/// Preserves the active tab's navigation stack so Menu returns directly to the
/// originating detail or Discover page without mutating Catalog filters.
struct TVTagBrowseView: View {
    @Bindable var model: AppModel
    let tag: String
    let route: AppRoute

    @State private var browser: TagBrowseModel?
    @State private var focusID: String?
    @State private var previewID: String?
    @State private var showFormPanel = false
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private var active: Bool {
        model.selectedNavigationPath.last == route && model.playerRoute == nil && !showFormPanel
    }

    var body: some View {
        ZStack(alignment: .top) {
            PosterPreviewWall(
                model: model,
                tab: model.selectedTab,
                sections: sections,
                active: active,
                focusID: focusID,
                normalTopInset: 0,
                localPreview: $previewID,
                drawsBackdrop: true,
                onFocus: { id in
                    focusID = id
                    if id.hasPrefix("tag-item-") {
                        let subjectID = String(id.dropFirst("tag-item-".count))
                        browser?.nearing(subjectID, columns: 6)
                    }
                },
                onBoundary: { direction in
                    if direction == .down, browser?.error == nil {
                        Task { await browser?.loadMore() }
                    }
                }
            )
            if previewID == nil {
                TVAmbientHeaderBackdrop(tint: TVDesignTokens.accent(for: scheme))
            }
        }
        .sheet(isPresented: $showFormPanel) {
            if let browser {
                DokiActionPanel(title: "按形式筛选") {
                    Button {
                        showFormPanel = false
                        Task { await browser.setForm(nil) }
                    } label: {
                        HStack {
                            Text("全部形式")
                            Spacer()
                            if browser.form == nil {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    ForEach(CatalogLibraryForm.allCases, id: \.self) { form in
                        Button {
                            showFormPanel = false
                            Task { await browser.setForm(form) }
                        } label: {
                            HStack {
                                Text(form.title)
                                Spacer()
                                if browser.form == form {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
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
            if focusID == nil {
                focusID = current.displayedSubjects.first.map { "tag-item-\($0.id)" } ?? "tag-sort-heat"
            }
        }
    }

    private var sections: [TVWallSection] {
        guard let browser else {
            return [
                TVWallSection(
                    id: "tag-loading",
                    header: AnyView(ProgressView("加载中…").tint(DokiTheme.accent).controlSize(.large).frame(maxWidth: .infinity)),
                    headerHeight: 300
                )
            ]
        }

        var result: [TVWallSection] = []
        let summaryText = [browser.subtitle, browser.countBadgeText]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

        result.append(
            TVWallSection(
                id: "tag-header",
                header: AnyView(
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("#")
                                .font(.system(size: 46, weight: .bold, design: .rounded))
                                .foregroundStyle(DokiTheme.accent)
                            Text(browser.primaryTag)
                                .font(DokiType.pageTitle)
                                .lineLimit(1)
                        }
                        if !summaryText.isEmpty {
                            Text(summaryText)
                                .font(DokiType.body)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(.horizontal, 64)
                    .padding(.bottom, 14)
                ),
                headerHeight: 164
            )
        )

        var controls: [TVWallItem] = []
        for sort in TagBrowseModel.Sort.allCases {
            let selected = browser.sort == sort
            controls.append(
                pillControl(
                    id: "tag-sort-\(sort.rawValue)",
                    title: sort.shortTitle,
                    symbol: selected ? "checkmark" : nil,
                    selected: selected,
                    width: selected ? 176 : 148
                ) {
                    Task { await browser.setSort(sort) }
                }
            )
        }
        let formTitle = browser.form.map { "形式：\($0.title)" } ?? "形式"
        controls.append(
            pillControl(
                id: "tag-form",
                title: formTitle,
                symbol: "line.3.horizontal.decrease",
                selected: browser.form != nil,
                width: browser.form == nil ? 168 : 220
            ) {
                showFormPanel = true
            }
        )
        controls.append(
            pillControl(
                id: "tag-hide-followed",
                title: "隐藏已追",
                symbol: browser.hideFollowed ? "eye.slash.fill" : "eye",
                selected: browser.hideFollowed,
                width: 210
            ) {
                browser.hideFollowed.toggle()
            }
        )
        controls.append(
            pillControl(
                id: "tag-open-catalog",
                title: "在番剧库筛选",
                symbol: "slider.horizontal.3",
                selected: false,
                width: 256
            ) {
                browser.openInCatalog()
            }
        )
        result.append(
            TVWallSection(
                id: "tag-controls",
                headerHeight: 10,
                size: CGSize(width: 200, height: 64),
                gap: 18,
                spacing: 22,
                items: controls
            )
        )

        if !browser.relatedTags.isEmpty {
            var relatedItems: [TVWallItem] = browser.relatedTags.map { related in
                let selected = browser.secondaryTags.contains(related)
                let width = min(260, max(138, CGFloat(related.count) * 24 + 78))
                return TVWallItem(
                    id: "tag-related-\(related)",
                    label: selected ? "取消叠加标签 \(related)" : "叠加标签 \(related)",
                    menu: [
                        TVWallCommand(title: "单独浏览「#\(related)」") {
                            model.openTagSearch(related)
                        }
                    ],
                    revision: AnyHashable("related|\(related)|\(selected)|\(scheme == .dark)"),
                    focusScale: 1.04,
                    width: width,
                    content: { focused in
                        AnyView(
                            HStack(spacing: 7) {
                                Image(systemName: selected ? "checkmark" : "plus")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(
                                        focused
                                            ? TVDesignTokens.focusText(for: scheme)
                                            : (selected ? TVDesignTokens.accent(for: scheme) : Color.secondary)
                                    )
                                Text(related)
                                    .font(.system(size: 19, weight: selected || focused ? .semibold : .medium))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .foregroundStyle(
                                focused
                                    ? TVDesignTokens.focusText(for: scheme)
                                    : (selected ? Color.primary : Color.primary.opacity(0.80))
                            )
                            .background {
                                if focused {
                                    Capsule().fill(TVDesignTokens.focusFill(for: scheme))
                                } else if selected {
                                    Capsule().fill(TVDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.22 : 0.14))
                                } else {
                                    Capsule().fill(TVDesignTokens.surface1(for: scheme).opacity(0.65))
                                }
                            }
                            .overlay {
                                if !focused {
                                    Capsule().strokeBorder(
                                        selected
                                            ? TVDesignTokens.accent(for: scheme).opacity(0.65)
                                            : TVDesignTokens.hairline(for: scheme),
                                        lineWidth: 1
                                    )
                                }
                            }
                            .shadow(
                                color: TVDesignTokens.focusShadow(for: scheme, focused: focused),
                                radius: focused ? 14 : 0,
                                y: focused ? 5 : 0
                            )
                        )
                    },
                    select: {
                        Task { await browser.toggleSecondaryTag(related) }
                    }
                )
            }
            if browser.hasActiveRefinements {
                relatedItems.append(
                    pillControl(
                        id: "tag-reset",
                        title: "重置筛选",
                        symbol: "arrow.counterclockwise",
                        selected: false,
                        width: 184
                    ) {
                        Task { await browser.resetRefinements() }
                    }
                )
            }
            result.append(
                TVWallSection(
                    id: "tag-related",
                    headerHeight: 4,
                    size: CGSize(width: 168, height: 48),
                    gap: 14,
                    spacing: 28,
                    items: relatedItems
                )
            )
        }

        if !browser.displayedSubjects.isEmpty {
            let items = browser.displayedSubjects.map { subject in
                let detail = subject.year > 0 ? String(subject.year) : nil
                return TVWallItem.poster(
                    subject,
                    prefix: "tag-item",
                    detail: detail,
                    rating: subject.rating,
                    focusRing: CatalogView.posterFocusRing
                ) {
                    focusID = "tag-item-\(subject.id)"
                    if previewID == nil {
                        withAnimation(PosterPreviewMotion.animation(reduced: reduceMotion)) {
                            previewID = subject.id
                        }
                    } else {
                        model.pushSubjectRoute(.subject(subject.id))
                    }
                }
            }
            result.append(TVWallSection(id: "tag-grid", grid: true, revealsWholeRow: true, items: items))
        }

        if let error = browser.error {
            result.append(
                TVWallSection(
                    id: "tag-error",
                    header: AnyView(Text(error).font(DokiType.caption).padding(24)),
                    headerHeight: 70,
                    size: CGSize(width: 240, height: 64),
                    items: [pillControl(id: "tag-retry", title: "重试", symbol: "arrow.clockwise", selected: false, width: 220) {
                        Task { await browser.loadMore() }
                    }]
                )
            )
        } else if browser.isLoading {
            result.append(
                TVWallSection(
                    id: "tag-paging",
                    header: AnyView(ProgressView().tint(DokiTheme.accent).controlSize(.large).frame(maxWidth: .infinity)),
                    headerHeight: 100
                )
            )
        } else if browser.displayedSubjects.isEmpty {
            var emptyItems: [TVWallItem] = []
            if browser.hasActiveRefinements {
                emptyItems.append(
                    pillControl(id: "tag-empty-reset", title: "重置筛选", symbol: "arrow.counterclockwise", selected: false, width: 220) {
                        Task { await browser.resetRefinements() }
                    }
                )
            }
            result.append(
                TVWallSection(
                    id: "tag-empty",
                    header: AnyView(
                        Text(browser.hideFollowed && !browser.rawSubjects.isEmpty ? "已隐藏全部已追作品" : "当前条件暂无匹配作品")
                            .font(DokiType.body)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 64)
                            .padding(.top, 24)
                    ),
                    headerHeight: 96,
                    size: CGSize(width: 220, height: 64),
                    items: emptyItems
                )
            )
        }

        return result
    }

    private func pillControl(
        id: String,
        title: String,
        symbol: String? = nil,
        selected: Bool,
        width: CGFloat,
        action: @escaping () -> Void
    ) -> TVWallItem {
        TVWallItem(
            id: id,
            label: title,
            revision: AnyHashable("ctrl|\(id)|\(title)|\(symbol ?? "")|\(selected)"),
            focusScale: 1.04,
            width: width,
            content: { focused in
                AnyView(TVSurfacePill(
                    title: title,
                    symbol: symbol,
                    selected: selected,
                    focused: focused,
                    fillsWidth: true
                ))
            },
            select: action
        )
    }
}
