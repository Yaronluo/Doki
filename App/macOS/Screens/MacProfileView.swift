import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

enum MacProfileLogic {
    static var orderedFilters: [LibraryFilter] {
        [
            .watching,
            .all,
            .today,
            .planned,
            .completed,
            .paused,
            .dropped
        ]
    }

    static func initialFilter(current: LibraryFilter, counts: [LibraryFilter: Int]) -> LibraryFilter {
        if current == .all, (counts[.watching] ?? 0) > 0 {
            return .watching
        }
        return current
    }

    static func ambientSpotlightSubject(
        continueItems: [ContinueWatchingItem],
        entries: [LibraryEntry],
        allFollowed: [Subject]
    ) -> Subject? {
        continueItems.first?.subject ?? entries.first?.subject ?? allFollowed.first
    }

    static func progressFraction(for entry: LibraryEntry) -> Double? {
        if let resume = entry.resumeFraction {
            return min(1.0, max(0.0, resume))
        }
        if let watched = entry.watchedCount,
           watched > 0,
           let total = entry.totalEpisodes,
           total > 0 {
            return min(1.0, max(0.0, Double(watched) / Double(total)))
        }
        return nil
    }

    static func badgeTitle(for entry: LibraryEntry, filter: LibraryFilter) -> String? {
        if entry.showsTodayBadge(in: filter) {
            return "今日"
        }
        if entry.showsCompletedBadge(in: filter) {
            return "已看完"
        }
        return nil
    }

    static func metadataLine(for entry: LibraryEntry) -> String {
        var parts: [String] = []
        if entry.subject.year > 0 {
            parts.append(String(entry.subject.year))
        }
        let genres = entry.subject.genres.prefix(2).filter { !$0.isEmpty }
        if !genres.isEmpty {
            parts.append(genres.joined(separator: " · "))
        }
        if let total = entry.totalEpisodes, total > 0 {
            parts.append("全 \(total) 话")
        }
        return parts.joined(separator: " · ")
    }
}

struct MacProfileView: View {
    @Bindable var model: AppModel
    var viewportSize: CGSize = CGSize(width: 1200, height: 780)
    var initialListMode: Bool? = nil

    @AppStorage("doki.mac.profile.listMode") private var storedListMode = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlackDark
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dokiMacTabActive) private var isTabActive

    @State private var measuredWidth: CGFloat?
    @State private var didApplyInitialFilter = false
    @Namespace private var filterBarNamespace

    private var listMode: Bool {
        initialListMode ?? storedListMode
    }

    private var effectiveWidth: CGFloat {
        measuredWidth ?? viewportSize.width
    }

    private var layoutMetrics: (columns: Int, width: CGFloat, height: CGFloat) {
        MacCatalogLogic.cardSize(for: effectiveWidth)
    }

    private var continueItems: [ContinueWatchingItem] {
        model.profileContinueItems
    }

    private var entries: [LibraryEntry] {
        model.libraryEntries(filter: model.libraryFilter, sort: model.librarySort)
    }

    private func spotlightSubject(entries: [LibraryEntry], continueItems: [ContinueWatchingItem]) -> Subject? {
        MacProfileLogic.ambientSpotlightSubject(
            continueItems: continueItems,
            entries: entries,
            allFollowed: model.allFollowedSubjects
        )
    }

    var body: some View {
        let metrics = layoutMetrics
        let currentContinue = continueItems
        let currentEntries = entries
        let spotlight = spotlightSubject(entries: currentEntries, continueItems: currentContinue)

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                profileHero
                    .padding(.top, 56)
                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)

                continueWatchingSection(items: currentContinue)
                    .padding(.top, 6)

                quickAccessRow
                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                    .padding(.top, 6)

                libraryHeader(count: currentEntries.count)
                    .padding(.top, 6)

                libraryFilterBar
                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)

                libraryContentRows(entries: currentEntries, metrics: metrics)
            }
            .padding(.bottom, 44)
        }
        .macPreserveScrollOffset()
        .dokiScrollActivity()
        .macDebouncedWidth(debounceMilliseconds: 120, threshold: 12) { newWidth in
            measuredWidth = newWidth
        }
        .background {
            MacCatalogAmbientBackdrop(subject: spotlight)
        }
        .macImmersiveScrollChrome(title: "我的")
        .toolbar {
            if isTabActive {
                ToolbarSpacer(.flexible)
                ToolbarItemGroup(placement: .primaryAction) {
                    viewModePicker
                    moreMenu
                }
            }
        }
        .accessibilityIdentifier("profile-root")
        .task {
            if !didApplyInitialFilter {
                didApplyInitialFilter = true
                let preferred = MacProfileLogic.initialFilter(
                    current: model.libraryFilter,
                    counts: model.libraryCounts
                )
                if model.libraryFilter != preferred {
                    model.libraryFilter = preferred
                }
            }
            model.prepareContinueWatchingStills()
            await model.preloadLibraryEpisodes(limit: 24)
        }
    }

    // MARK: - Toolbar

    private var viewModePicker: some View {
        Picker("视图", selection: Binding(
            get: { listMode },
            set: { newValue in
                if reduceMotion {
                    storedListMode = newValue
                } else {
                    withAnimation(MacMotion.snappy) {
                        storedListMode = newValue
                    }
                }
            }
        )) {
            Label("海报墙", systemImage: "square.grid.2x2")
                .tag(false)
            Label("列表", systemImage: "list.bullet.rectangle")
                .tag(true)
        }
        .pickerStyle(.segmented)
        .frame(width: 92)
        .help(listMode ? "切换为高清海报墙" : "切换为映匣富信息列表")
        .accessibilityIdentifier("profile-view-mode")
    }

    private var moreMenu: some View {
        Menu {
            Button {
                Task { await model.refreshCurrentPage(force: true, coldStart: false) }
            } label: {
                Label("立即刷新", systemImage: "arrow.clockwise")
            }

            Menu("外观") {
                Picker("外观模式", selection: $model.appearanceMode) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            }

            NavigationLink(value: AppRoute.playbackHistory) {
                Label("播放历史", systemImage: "clock")
            }

            NavigationLink(value: AppRoute.offlinePacks) {
                Label("离线缓存", systemImage: "arrow.down.circle")
            }

            Button {
                openSettings()
            } label: {
                Label("打开设置…", systemImage: "gearshape")
            }

            Divider()

            NavigationLink(value: AppRoute.about) {
                Label("关于 Doki", systemImage: "info.circle")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .help("更多个人与外观选项")
        .accessibilityLabel("更多选项")
        .accessibilityIdentifier("profile-more-menu")
    }

    // MARK: - ① Frameless Editorial Profile Hero

    private var heroSurface: Color {
        MacDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency)
    }

    private var heroBorder: Color {
        MacDesignTokens.hairline(for: scheme)
    }

    private var profileHero: some View {
        let isCompact = effectiveWidth < 980

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 18) {
                avatarView(size: isCompact ? 56 : 68)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .center, spacing: 9) {
                        Text(model.profileDisplayName)
                            .font(.system(size: isCompact ? 22 : 26, weight: .bold))
                            .tracking(-0.4)
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        accountStatusPill
                    }

                    Text(model.profileHandle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if !isCompact {
                        inlineStatsStrip
                            .padding(.top, 2)
                    }
                }

                Spacer(minLength: 12)

                HStack(spacing: 8) {
                    if model.isBangumiSignedIn {
                        Button {
                            Task { await model.syncAll(trigger: .manual) }
                        } label: {
                            Label(model.isSyncingAll ? "同步中" : "同步", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(MacGlassPillButtonStyle(height: 34, horizontalPadding: 13))
                        .disabled(model.isSyncingAll)
                        .help("立即同步 Bangumi 追番与跨端进度、偏好")
                    }

                    accountActionLink
                }
            }

            if isCompact {
                inlineStatsStrip
            }
        }
        .padding(.vertical, 4)
    }

    private var inlineStatsStrip: some View {
        let watchingCount = model.libraryCounts[.watching] ?? 0
        let completedCount = model.libraryCounts[.completed] ?? 0
        let plannedCount = model.libraryCounts[.planned] ?? 0
        let historyCount = model.profileLocalHistoryCount

        return HStack(spacing: 14) {
            inlineStatButton(title: "在看", value: watchingCount, filter: .watching)
            statDivider
            inlineStatButton(title: "已看", value: completedCount, filter: .completed)
            statDivider
            inlineStatButton(title: "想看", value: plannedCount, filter: .planned)
            statDivider
            NavigationLink(value: AppRoute.playbackHistory) {
                HStack(spacing: 4) {
                    Text("历史")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("\(historyCount)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.primary)
                }
            }
            .buttonStyle(.plain)
            .help("查看播放历史")
            .accessibilityIdentifier("profile-history-link")
        }
    }

    private var statDivider: some View {
        Text("·")
            .font(.caption)
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    private func inlineStatButton(title: String, value: Int, filter: LibraryFilter) -> some View {
        let active = model.libraryFilter == filter
        return Button {
            withAnimation(reduceMotion ? nil : MacMotion.snappy) {
                model.libraryFilter = filter
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption.weight(active ? .semibold : .medium))
                    .foregroundStyle(active ? .primary : .secondary)
                Text("\(value)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, active ? 8 : 0)
            .padding(.vertical, active ? 3 : 0)
            .background(
                active ? MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency) : .clear,
                in: Capsule()
            )
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
        .help("筛选「\(title)」作品")
    }

    private var quickAccessRow: some View {
        let historyCount = model.profileLocalHistoryCount
        let recentTitle = model.playbackHistoryItems.first?.title
        let _ = model.offlinePackRevision
        let packs = model.listedOfflinePacks()
        let packBytes = packs.reduce(Int64(0)) { $0 + max(0, $1.byteCount) }
        let packSubtitle = packs.isEmpty
            ? "暂无已缓存分集"
            : "\(packs.count) 话 · \(ByteCountFormatter.string(fromByteCount: packBytes, countStyle: .file))"

        return HStack(spacing: 12) {
            NavigationLink(value: AppRoute.playbackHistory) {
                MacQuickAccessTile(
                    icon: "clock",
                    title: "播放历史",
                    subtitle: historyCount == 0
                        ? "暂无记录"
                        : (recentTitle.map { "\(historyCount) 条 · 最近：\($0)" } ?? "\(historyCount) 条本机记录")
                )
            }
            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.985))

            NavigationLink(value: AppRoute.offlinePacks) {
                MacQuickAccessTile(
                    icon: "arrow.down.circle",
                    title: "离线缓存",
                    subtitle: packSubtitle
                )
            }
            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.985))
        }
    }

    @ViewBuilder
    private func avatarView(size: CGFloat) -> some View {
        if let avatarURL = model.profileAvatarURL {
            DokiArtworkView(
                assetName: nil,
                title: model.profileDisplayName,
                accentHex: "FB7299",
                remoteURL: avatarURL,
                retainWhileLoading: true,
                pixelLimit: 240
            )
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay {
                Circle().strokeBorder(
                    scheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.10),
                    lineWidth: 1
                )
            }
        } else {
            ZStack {
                Circle()
                    .fill(MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency))
                Image(systemName: model.isBangumiSignedIn ? "person.fill" : "person")
                    .font(.system(size: size * 0.40, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(width: size, height: size)
            .overlay {
                Circle().strokeBorder(heroBorder, lineWidth: 1)
            }
        }
    }

    private var accountStatusPill: some View {
        let text: String
        let dotColor: Color
        let pendingCount = model.bangumiPendingSyncCount
        if model.isBangumiSignedIn {
            if model.bangumiHasSyncFailure {
                text = pendingCount > 0 ? "同步失败 · \(pendingCount) 项" : "同步异常"
                dotColor = .orange
            } else if model.accountError != nil {
                text = "拉取异常"
                dotColor = .orange
            } else if pendingCount > 0 {
                text = "\(pendingCount) 项待同步"
                dotColor = .orange
            } else {
                text = "已同步"
                dotColor = MacDesignTokens.live(for: scheme)
            }
        } else if model.accountSessionExpired {
            text = "授权已过期"
            dotColor = .orange
        } else {
            text = "游客模式"
            dotColor = .secondary
        }

        return HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
            in: Capsule()
        )
    }

    private var accountActionLink: some View {
        NavigationLink(value: AppRoute.bangumiAuth) {
            HStack(spacing: 5) {
                Text(model.isBangumiSignedIn ? "账号管理" : "登录 Bangumi")
                    .font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
            }
            .foregroundStyle(
                model.isBangumiSignedIn ? Color.primary : MacDesignTokens.ctaText(for: scheme)
            )
            .padding(.horizontal, 15)
            .frame(height: 34)
            .background(
                model.isBangumiSignedIn
                    ? MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency)
                    : MacDesignTokens.ctaFill(for: scheme),
                in: Capsule()
            )
            .overlay {
                if model.isBangumiSignedIn {
                    Capsule().strokeBorder(heroBorder, lineWidth: 0.75)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("profile-account-link")
    }

    // MARK: - ② Netflix-Style Continue Watching

    private func continueWatchingSection(items: [ContinueWatchingItem]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            MacShelfHeader(title: "继续观看") {
                NavigationLink(value: AppRoute.playbackHistory) {
                    MacShelfTrailingLabel(title: "全部历史")
                }
                .buttonStyle(.plain)
            }

            if items.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "play.tv")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("暂无续播记录，找部新番开始看吧")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("去发现页") {
                        model.selectedTab = .discover
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(heroSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(heroBorder, lineWidth: 0.75)
                }
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            } else {
                MacHorizontalRail {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(items) { item in
                            MacContinueStillCard(model: model, item: item, width: 268) {
                                model.resume(item)
                            }
                            .accessibilityIdentifier("profile-continue-\(item.subject.id)")
                        }
                    }
                    .padding(.vertical, 2)
                }
                .task(id: items.map(\.id)) {
                    model.prepareContinueWatchingStills()
                }
            }
        }
    }

    // MARK: - ③ Merged Library Section

    private func libraryHeader(count: Int) -> some View {
        MacShelfHeader(title: "我的追番", badge: count == 0 ? nil : "\(count)") {
            sortMenu
        }
    }

    private var sortMenu: some View {
        Menu {
            ForEach(LibrarySort.allCases) { sort in
                Toggle(
                    sort.title,
                    isOn: Binding(
                        get: { model.librarySort == sort },
                        set: { _ in model.librarySort = sort }
                    )
                )
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.caption.weight(.semibold))
                Text("排序：\(model.librarySort.title)")
                    .font(.subheadline.weight(.medium))
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .opacity(0.65)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(pillInactiveFill, in: Capsule())
            .overlay {
                Capsule().strokeBorder(pillBorderColor(active: false), lineWidth: 0.75)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityIdentifier("library-sort")
    }

    private var libraryFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MacProfileLogic.orderedFilters) { filter in
                    let selected = model.libraryFilter == filter
                    let count = model.libraryCounts[filter] ?? 0
                    Button {
                        withAnimation(reduceMotion ? nil : MacMotion.snappy) {
                            model.libraryFilter = filter
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if filter == .today, count > 0 {
                                Circle()
                                    .fill(MacDesignTokens.accent(for: scheme))
                                    .frame(width: 6, height: 6)
                            }
                            Text(filter.title)
                                .font(.subheadline.weight(selected ? .semibold : .medium))
                            Text("\(count)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .contentTransition(.numericText())
                                .foregroundStyle(selected ? MacDesignTokens.ctaText(for: scheme).opacity(0.80) : .secondary)
                        }
                        .foregroundStyle(selected ? MacDesignTokens.ctaText(for: scheme) : .primary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background {
                            ZStack {
                                Capsule().fill(pillInactiveFill)
                                if selected {
                                    Capsule()
                                        .fill(MacDesignTokens.ctaFill(for: scheme))
                                        .matchedGeometryEffect(id: "mac-profile-filter-selection", in: filterBarNamespace)
                                }
                            }
                        }
                        .overlay {
                            Capsule().strokeBorder(
                                pillBorderColor(active: selected),
                                lineWidth: selected ? 0 : 0.75
                            )
                        }
                    }
                    .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
                    .accessibilityIdentifier("library-filter-\(filter.rawValue)")
                }
            }
            .padding(.vertical, 1)
        }
    }

    @ViewBuilder
    private func libraryContentRows(
        entries: [LibraryEntry],
        metrics: (columns: Int, width: CGFloat, height: CGFloat)
    ) -> some View {
        if entries.isEmpty {
            emptyLibraryState
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
        } else if listMode {
            let listCols = MacCatalogLogic.listColumns(for: effectiveWidth)
            let rows = MacGridRows.chunk(entries, columns: listCols)
            ForEach(rows) { row in
                HStack(alignment: .top, spacing: 16) {
                    ForEach(row.items) { entry in
                        MacLibraryRichCard(
                            entry: entry,
                            filter: model.libraryFilter,
                            model: model
                        )
                    }
                    if row.items.count < listCols {
                        ForEach(0..<(listCols - row.items.count), id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            }
        } else {
            let rows = MacGridRows.chunk(entries, columns: metrics.columns)
            ForEach(rows) { row in
                HStack(alignment: .top, spacing: 18) {
                    ForEach(row.items) { entry in
                        MacLibraryPosterCard(
                            entry: entry,
                            filter: model.libraryFilter,
                            model: model,
                            width: metrics.width,
                            height: metrics.height
                        )
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                .padding(.bottom, 4)
            }
        }
    }

    private var emptyLibraryState: some View {
        let spec = model.libraryEmptyStateSpec(for: model.libraryFilter)

        return VStack(spacing: 12) {
            Image(systemName: spec.systemImage)
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(.secondary)
            Text(spec.title)
                .font(.headline)
                .multilineTextAlignment(.center)
            Text(spec.message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack(spacing: 10) {
                Button(spec.primaryAction.title) {
                    model.performLibraryEmptyAction(spec.primaryAction.action)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("library-empty-primary")
                if let secondary = spec.secondaryAction {
                    Button(secondary.title) {
                        model.performLibraryEmptyAction(secondary.action)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("library-empty-secondary")
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .padding(.horizontal, 24)
        .background(heroSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(heroBorder, lineWidth: 0.75)
        }
    }

    private var pillInactiveFill: Color {
        if reduceTransparency {
            return scheme == .dark ? Color(red: 0.16, green: 0.165, blue: 0.19) : Color.white
        }
        return scheme == .dark ? Color.white.opacity(0.085) : Color.white.opacity(0.84)
    }

    private func pillBorderColor(active: Bool) -> Color {
        if active { return .clear }
        return scheme == .dark ? .white.opacity(0.12) : .black.opacity(0.08)
    }
}

// MARK: - Library Poster Wall Card

private struct MacLibraryPosterCard: View {
    let entry: LibraryEntry
    let filter: LibraryFilter
    let model: AppModel
    var width: CGFloat
    var height: CGFloat

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var subject: Subject { entry.subject }
    private var progressFraction: Double? { MacProfileLogic.progressFraction(for: entry) }
    private var badgeTitle: String? { MacProfileLogic.badgeTitle(for: entry, filter: filter) }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button {
                model.pushMacSubject(subject.id)
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    ZStack(alignment: .topTrailing) {
                        DokiArtworkView(
                            assetName: subject.posterAsset,
                            title: subject.title,
                            accentHex: subject.accentHex,
                            remoteURL: subject.preferredCardPosterURL,
                            retainWhileLoading: true,
                            pixelLimit: MacDesignTokens.cardPosterPixelLimit,
                            animateTransition: true
                        )
                        .scaleEffect(hovering && !reduceMotion ? 1.028 : 1.0)
                        .frame(width: width, height: height)

                        HStack(alignment: .top, spacing: 6) {
                            if let badgeTitle {
                                Text(badgeTitle)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(
                                        badgeTitle == "今日" ? DokiTheme.accent.opacity(0.92) : Color.black.opacity(0.68),
                                        in: Capsule()
                                    )
                                    .padding(7)
                            }
                            Spacer(minLength: 0)
                            if let rating = subject.rating, rating > 0 {
                                Label(String(format: "%.1f", rating), systemImage: "star.fill")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(.black.opacity(0.68), in: Capsule())
                                    .padding(7)
                            }
                        }
                    }
                    .frame(width: width, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: MacDesignTokens.posterRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: MacDesignTokens.posterRadius, style: .continuous)
                            .strokeBorder(
                                MacDiscoverPalette.cardStroke(for: scheme, hovering: hovering),
                                lineWidth: hovering ? 1.25 : 0.75
                            )
                    }
                    .scaleEffect(hovering && !reduceMotion ? 1.024 : 1.0)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(subject.title)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if let status = entry.statusLine, !status.isEmpty {
                            Text(status)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(entry.isToday ? DokiTheme.accent : .secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(width: width, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.976))

            if hovering, !entry.wantsExplicitStart {
                Button {
                    model.playLibraryEntry(entry)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.95), in: Circle())
                        .shadow(color: .black.opacity(0.32), radius: 6, y: 2)
                }
                .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.90))
                .help(entry.playCommandTitle)
                .padding(9)
                .frame(width: width, height: height, alignment: .bottomTrailing)
                .transition(.opacity.combined(with: .scale(scale: 0.86)))
            }
        }
        .macDebouncedHover(isHovering: $hovering)
        .contextMenu {
            libraryContextMenu
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(entry.accessibilityLine))
        .accessibilityIdentifier("poster-\(subject.id)")
    }

    @ViewBuilder
    private var libraryContextMenu: some View {
        Button {
            model.playLibraryEntry(entry, fromStart: entry.follow == .completed)
        } label: {
            Label(entry.playCommandTitle, systemImage: "play.fill")
        }
        Menu("追番状态") {
            FollowStatusChoices(model: model, subject: subject, accessibilityIDPrefix: "context-follow-state")
        }
        Button {
            model.openLibrarySubject(subject)
        } label: {
            Label("查看详情", systemImage: "info.circle")
        }
    }
}

// MARK: - 映匣-style Rich Library Card

private struct MacLibraryRichCard: View {
    let entry: LibraryEntry
    let filter: LibraryFilter
    let model: AppModel

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var subject: Subject { entry.subject }
    private var progressFraction: Double? { MacProfileLogic.progressFraction(for: entry) }
    private var badgeTitle: String? { MacProfileLogic.badgeTitle(for: entry, filter: filter) }

    private var cardSurface: Color {
        if reduceTransparency {
            return scheme == .dark ? Color(red: 0.13, green: 0.135, blue: 0.16) : Color.white
        }
        return scheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.82)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let metadata = MacProfileLogic.metadataLine(for: entry)

        ZStack(alignment: .bottomTrailing) {
            Button {
                model.pushMacSubject(subject.id)
            } label: {
                HStack(alignment: .center, spacing: 14) {
                    ZStack(alignment: .topLeading) {
                        DokiArtworkView(
                            assetName: subject.posterAsset,
                            title: subject.title,
                            accentHex: subject.accentHex,
                            remoteURL: subject.preferredCardPosterURL,
                            retainWhileLoading: true,
                            pixelLimit: 480,
                            animateTransition: true
                        )
                        .scaleEffect(hovering && !reduceMotion ? 1.035 : 1.0)
                        .frame(width: 84, height: 126)

                        if let badgeTitle {
                            Text(badgeTitle)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(
                                    badgeTitle == "今日" ? DokiTheme.accent.opacity(0.92) : Color.black.opacity(0.68),
                                    in: Capsule()
                                )
                                .padding(6)
                        }
                    }
                    .frame(width: 84, height: 126)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(MacDiscoverPalette.cardStroke(for: scheme, hovering: false), lineWidth: 0.5)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .center, spacing: 8) {
                            Text(subject.title)
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: 4)

                            Text(entry.follow.title)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(DokiTheme.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(DokiTheme.accent.opacity(0.14), in: Capsule())
                        }

                        if let rating = subject.rating, rating > 0 {
                            HStack(spacing: 5) {
                                MacFiveStarStrip(rating: rating)
                                Text(String(format: "%.1f", rating))
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.primary)
                            }
                        }

                        if let status = entry.statusLine, !status.isEmpty {
                            Text(status)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(entry.isToday ? DokiTheme.accent : .primary)
                                .lineLimit(1)
                        }

                        if let progressFraction {
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08))
                                Capsule()
                                    .fill(DokiTheme.accent)
                                    .scaleEffect(x: max(0.02, min(1.0, progressFraction)), y: 1.0, anchor: .leading)
                            }
                            .frame(height: 4)
                            .padding(.vertical, 1)
                        }

                        if !metadata.isEmpty {
                            Text(metadata)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .padding(.trailing, 34)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 150, alignment: .leading)
                .background(cardSurface, in: shape)
                .overlay {
                    shape.strokeBorder(
                        MacDiscoverPalette.cardStroke(for: scheme, hovering: hovering),
                        lineWidth: hovering ? 1.2 : 0.75
                    )
                }
                .contentShape(shape)
            }
            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.985))

            if hovering || !entry.wantsExplicitStart {
                Button {
                    model.playLibraryEntry(entry, fromStart: entry.follow == .completed)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.95), in: Circle())
                }
                .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.90))
                .help(entry.playCommandTitle)
                .padding(12)
                .scaleEffect(hovering && !reduceMotion ? 1.06 : 1.0)
            }
        }
        .macDebouncedHover(isHovering: $hovering)
        .contextMenu {
            Button {
                model.playLibraryEntry(entry, fromStart: entry.follow == .completed)
            } label: {
                Label(entry.playCommandTitle, systemImage: "play.fill")
            }
            Menu("追番状态") {
                FollowStatusChoices(model: model, subject: subject, accessibilityIDPrefix: "context-follow-state")
            }
            Button {
                model.openLibrarySubject(subject)
            } label: {
                Label("查看详情", systemImage: "info.circle")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(entry.accessibilityLine))
        .accessibilityIdentifier("poster-\(subject.id)")
    }
}

private struct MacQuickAccessTile: View {
    let icon: String
    let title: String
    let subtitle: String

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 34, height: 34)
                .background(
                    MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.caption2.weight(.bold))
                .foregroundStyle(hovering ? .secondary : .tertiary)
                .offset(x: hovering && !reduceMotion ? 3 : 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            hovering
                ? MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency)
                : MacDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency),
            in: shape
        )
        .overlay {
            shape.strokeBorder(
                MacDesignTokens.hairline(for: scheme, hovering: hovering),
                lineWidth: hovering ? 1.1 : 0.75
            )
        }
        .macDebouncedHover(delayMilliseconds: 0, animation: MacMotion.micro, isHovering: $hovering)
    }
}
