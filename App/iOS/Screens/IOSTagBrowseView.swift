#if os(iOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Standalone iPhone browse screen for a Bangumi tag (`AppRoute.tagBrowse`).
/// Pushes onto the active tab's NavigationStack so native swipe-back returns
/// directly to the originating detail or Discover page without mutating Catalog.
struct IOSTagBrowseView: View {
    @Bindable var model: AppModel
    let tag: String
    var zoomNamespace: Namespace.ID? = nil
    var zoomCoordinator: IOSZoomCoordinator? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @State private var browser: TagBrowseModel?

    var body: some View {
        ZStack(alignment: .top) {
            IOSPalette.background(for: scheme, pureBlack: pureBlack).ignoresSafeArea()
            IOSAmbientHeaderBackdrop(subject: browser?.displayedSubjects.first)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let browser {
                        summaryLine(browser)
                            .padding(.horizontal, IOSMetrics.horizontalPadding)

                        primaryControlBar(browser)

                        if !browser.relatedTags.isEmpty {
                            relatedTagsBar(browser)
                        }

                        if browser.displayedSubjects.isEmpty {
                            VStack(spacing: 14) {
                                SharedBrowseStateView(
                                    isLoading: browser.isLoading,
                                    error: browser.error,
                                    isEmpty: true,
                                    emptyTitle: emptyTitle(browser),
                                    emptySystemImage: "tag",
                                    emptyDescription: emptyDescription(browser),
                                    retry: { Task { await browser.reload() } }
                                )
                                if !browser.isLoading && browser.error == nil && browser.hasActiveRefinements {
                                    Button("重置筛选条件") {
                                        Task { await browser.resetRefinements() }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(IOSPalette.accent)
                                }
                            }
                            .padding(.horizontal, IOSMetrics.horizontalPadding)
                            .padding(.top, 12)
                        } else {
                            IOSPosterGrid(
                                subjects: browser.displayedSubjects,
                                model: model,
                                ratingMeta: { subject in
                                    let tail = subject.year > 0 ? String(subject.year) : nil
                                    return (subject.rating, tail)
                                },
                                topTrailingDotColor: { subject in
                                    model.resolvedFollowState(for: subject.id) == .watching
                                        && (model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id))
                                        ? IOSPalette.accent : nil
                                },
                                sourcePrefix: "tag-\(browser.primaryTag)",
                                zoomNamespace: zoomNamespace,
                                zoomCoordinator: zoomCoordinator,
                                hasMore: browser.hasMore,
                                showsLoadingSkeletonRow: browser.isLoading,
                                onNearEnd: {
                                    if let last = browser.displayedSubjects.last {
                                        browser.nearing(last.id, columns: IOSMetrics.gridColumns)
                                    }
                                }
                            )
                            .padding(.horizontal, IOSMetrics.horizontalPadding)
                            .padding(.top, 2)

                            if browser.isLoading {
                                ProgressView()
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                            } else if let error = browser.error {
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
                        }
                    } else {
                        ProgressView("加载中…")
                            .frame(maxWidth: .infinity, minHeight: 240)
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 96)
            }
        }
        .navigationTitle("# \(tag)")
        .navigationBarTitleDisplayMode(.large)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if let browser {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            browser.hideFollowed.toggle()
                        } label: {
                            if browser.hideFollowed {
                                Label("隐藏已追作品", systemImage: "checkmark")
                            } else {
                                Label("隐藏已追作品", systemImage: "eye.slash")
                            }
                        }

                        Button {
                            browser.openInCatalog()
                        } label: {
                            Label("在番剧库中高级筛选", systemImage: "slider.horizontal.3")
                        }

                        if browser.hasActiveRefinements {
                            Divider()
                            Button(role: .destructive) {
                                Task { await browser.resetRefinements() }
                            } label: {
                                Label("重置全部筛选", systemImage: "arrow.counterclockwise")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityIdentifier("tag-browse-more-menu")
                }
            }
        }
        .tint(Color.primary)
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

    private func summaryLine(_ browser: TagBrowseModel) -> some View {
        HStack(spacing: 8) {
            Text(browser.subtitle)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 8)
            if let badge = browser.countBadgeText {
                Text(badge)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.primary.opacity(scheme == .dark ? 0.10 : 0.06), in: Capsule())
                    .accessibilityIdentifier("tag-browse-count")
            }
        }
    }

    private func primaryControlBar(_ browser: TagBrowseModel) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(TagBrowseModel.Sort.allCases) { sort in
                    let selected = browser.sort == sort
                    Button {
                        Task { await browser.setSort(sort) }
                    } label: {
                        Text(sort.shortTitle)
                            .font(.subheadline.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? IOSPalette.primaryCTAForeground(for: scheme) : .primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                selected
                                    ? IOSPalette.primaryCTABackground(for: scheme)
                                    : Color.primary.opacity(scheme == .dark ? 0.10 : 0.06),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("tag-browse-sort-\(sort.rawValue)")
                }

                Menu {
                    Button {
                        Task { await browser.setForm(nil) }
                    } label: {
                        if browser.form == nil {
                            Label("全部形式", systemImage: "checkmark")
                        } else {
                            Text("全部形式")
                        }
                    }
                    Divider()
                    ForEach(CatalogLibraryForm.allCases, id: \.self) { form in
                        Button {
                            Task { await browser.setForm(form) }
                        } label: {
                            if browser.form == form {
                                Label(form.title, systemImage: "checkmark")
                            } else {
                                Text(form.title)
                            }
                        }
                    }
                } label: {
                    let active = browser.form != nil
                    HStack(spacing: 4) {
                        Text(browser.form?.title ?? "形式")
                            .font(.subheadline.weight(active ? .semibold : .medium))
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .opacity(0.75)
                    }
                    .foregroundStyle(active ? IOSPalette.primaryCTAForeground(for: scheme) : .primary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(
                        active
                            ? IOSPalette.primaryCTABackground(for: scheme)
                            : Color.primary.opacity(scheme == .dark ? 0.10 : 0.06),
                        in: Capsule()
                    )
                }
                .tint(browser.form != nil ? IOSPalette.primaryCTAForeground(for: scheme) : Color.primary)
                .accessibilityIdentifier("tag-browse-form-menu")

                Button {
                    browser.hideFollowed.toggle()
                } label: {
                    let active = browser.hideFollowed
                    HStack(spacing: 4) {
                        Image(systemName: active ? "eye.slash.fill" : "eye.slash")
                            .font(.caption.weight(.semibold))
                        Text("隐藏已追")
                            .font(.subheadline.weight(active ? .semibold : .medium))
                    }
                    .foregroundStyle(active ? IOSPalette.primaryCTAForeground(for: scheme) : .primary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(
                        active
                            ? IOSPalette.primaryCTABackground(for: scheme)
                            : Color.primary.opacity(scheme == .dark ? 0.10 : 0.06),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tag-browse-hide-followed")
            }
            .padding(.horizontal, IOSMetrics.horizontalPadding)
        }
    }

    private func relatedTagsBar(_ browser: TagBrowseModel) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(browser.relatedTags, id: \.self) { related in
                    let selected = browser.secondaryTags.contains(related)
                    Button {
                        Task { await browser.toggleSecondaryTag(related) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: selected ? "xmark" : "plus")
                                .font(.system(size: 10, weight: .bold))
                            Text(related)
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(selected ? .white : .primary.opacity(0.84))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            selected
                                ? IOSPalette.accent
                                : Color.primary.opacity(scheme == .dark ? 0.08 : 0.05),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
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
            .padding(.horizontal, IOSMetrics.horizontalPadding)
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
        return "内容会在后台自动更新，请稍后再试。"
    }
}
#endif
