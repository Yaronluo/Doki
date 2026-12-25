import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

private enum TVPendingHistoryDelete: Equatable {
    case subject(PlaybackHistoryGroup)
    case episode(PlaybackHistoryItem)

    var dialogTitle: String {
        switch self {
        case .subject(let group):
            if group.hasMultipleEpisodes {
                return "删除《\(group.title)》的全部 \(group.episodeCount) 条播放记录？"
            }
            return "删除这条本机播放记录？"
        case .episode(let item):
            return "删除「\(item.episodeLine)」的播放记录？"
        }
    }
}

/// 播放历史 is a content page: a compact header, then one horizontal show row
/// per calendar day. Every show appears exactly once (globally merged by
/// `subjectID`, represented by its latest watched episode) — there is no
/// separate "continue watching" copy — and the card's default action always
/// targets its own latest episode. Older chapters of a show are accessible
/// through the long-press menu or the management page.
struct PlaybackHistoryView: View {
    @Bindable var model: AppModel
    @State private var pendingDelete: TVPendingHistoryDelete?
    @State private var inspectingSubjectID: String?
    @State private var visibleLimit = 60

    private struct InspectingSubjectRoute: Identifiable {
        let id: String
    }

    private enum Layout {
        static let headerHeight: CGFloat = 132
        static let cardWidth: CGFloat = 560
        static let cardHeight: CGFloat = 232
        static let rowGap: CGFloat = 30
        static let sectionGap: CGFloat = 26
        static let controlHeight: CGFloat = 58
    }

    private var active: Bool {
        model.selectedNavigationPath.last == .playbackHistory
            && model.playerRoute == nil
            && inspectingSubjectID == nil
    }

    var body: some View {
        TVContentWall(
            sections: sections,
            active: active,
            focusID: model.historyDefaultFocusID,
            onFocus: { model.historyFocusID = $0 },
            onBoundary: model.wallBoundary,
            onViewport: { _ in }
        )
        .background(DokiBackground())
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: model.playbackHistoryGroups.map(\.subjectID)) { _, _ in
            model.preparePlaybackHistoryStills()
        }
        .task {
            model.prepareContinueWatchingStills()
            model.preparePlaybackHistoryStills()
            await model.refreshPlaybackHistory()
            model.preparePlaybackHistoryStills()
        }
        .sheet(
            item: Binding(
                get: { inspectingSubjectID.map(InspectingSubjectRoute.init) },
                set: { inspectingSubjectID = $0?.id }
            )
        ) { route in
            TVPlaybackHistorySubjectSheet(
                model: model,
                subjectID: route.id,
                onDismiss: { inspectingSubjectID = nil }
            )
        }
        .confirmationDialog(
            pendingDelete?.dialogTitle ?? "删除这条本机播放记录？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(model.canSyncHistoryDeletion ? "只从此设备移除" : "删除", role: .destructive) {
                performPendingDelete(shared: false)
            }
            if model.canSyncHistoryDeletion {
                Button("从所有同步设备删除", role: .destructive) {
                    performPendingDelete(shared: true)
                }
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("此操作仅影响播放历史。Bangumi 的已看标记会保留。")
        }
    }

    private func performPendingDelete(shared: Bool) {
        switch pendingDelete {
        case .subject(let group):
            model.removePlaybackHistory(group, shared: shared)
        case .episode(let item):
            model.removePlaybackHistory(item, shared: shared)
        case nil:
            break
        }
        pendingDelete = nil
    }

    private var sections: [TVWallSection] {
        let allGroups = model.playbackHistoryGroups
        var result: [TVWallSection] = [
            TVWallSection(
                id: "history-header",
                header: AnyView(header),
                headerHeight: Layout.headerHeight
            ),
            TVWallSection(
                id: "history-controls",
                headerHeight: 0,
                size: CGSize(width: 250, height: Layout.controlHeight),
                gap: 18,
                spacing: 12,
                items: [
                    .control("history-manage", title: "管理记录", symbol: "slider.horizontal.3") {
                        model.openPlaybackHistoryManage()
                    },
                    .control(
                        "history-sync",
                        title: model.isBangumiSignedIn ? "立即同步" : "登录后同步",
                        symbol: "arrow.clockwise"
                    ) {
                        Task { await model.refreshPlaybackHistory(force: true) }
                    },
                ]
            ),
        ]

        if let error = model.historyError, !error.isEmpty {
            result.append(TVWallSection(
                id: "history-error",
                header: AnyView(
                    Text(error)
                        .font(DokiType.caption)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 64)
                        .padding(.vertical, 8)
                ),
                headerHeight: 46
            ))
        }

        let visibleGroups = Array(allGroups.prefix(max(visibleLimit, 60)))
        let days = PlaybackHistoryGrouping.days(visibleGroups)
        if days.isEmpty {
            result.append(TVWallSection(
                id: "history-empty",
                header: AnyView(
                    VStack(alignment: .leading, spacing: 8) {
                        Text("这台电视上还没有播放记录")
                            .font(DokiType.sectionTitle)
                            .foregroundStyle(.primary)
                        Text(model.playbackHistoryEmptyMessage)
                            .font(DokiType.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 64)
                ),
                headerHeight: 92
            ))
            result.append(TVWallSection(
                id: "history-empty-action",
                headerHeight: 0,
                size: CGSize(width: 220, height: 58),
                items: [
                    .control("history-go-discover", title: "去发现", symbol: "sparkles") {
                        model.selectedTab = .discover
                    }
                ]
            ))
        } else {
            for group in days {
                result.append(TVWallSection(
                    id: "history-day-\(Int(group.day.timeIntervalSince1970))",
                    header: AnyView(sectionTitle(group.title, count: group.items.count)),
                    headerHeight: 48,
                    size: CGSize(width: Layout.cardWidth, height: Layout.cardHeight),
                    gap: Layout.rowGap,
                    items: group.items.map(row(for:))
                ))
            }
        }

        if allGroups.count > visibleGroups.count {
            result.append(TVWallSection(
                id: "history-more",
                headerHeight: 12,
                size: CGSize(width: 360, height: Layout.controlHeight),
                items: [
                    .control(
                        "history-more",
                        title: "显示更多（剩余 \(allGroups.count - visibleGroups.count) 部）",
                        symbol: "chevron.down"
                    ) {
                        visibleLimit += 60
                    },
                ]
            ))
        }
        result.append(TVWallSection(
            id: "history-footer",
            header: AnyView(
                Text("Bangumi 只同步收藏与已看，不提供跨设备秒数同步。")
                    .font(DokiType.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 64)
            ),
            headerHeight: 52
        ))
        return result
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text("播放历史")
                    .font(DokiType.compactPageTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(model.playbackHistoryStatusText)
                    .font(DokiType.compactPageSubtitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 24)
            Text(model.playbackHistoryCountText)
                .font(DokiType.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 64)
        .padding(.top, 4)
    }

    private func sectionTitle(_ title: String, count: Int) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Capsule()
                .fill(DokiTheme.accent)
                .frame(width: 4, height: 22)
            Text(title)
                .font(DokiType.sectionTitle)
            Text("\(count) 部")
                .font(.system(size: 16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(Color.primary.opacity(0.08), in: Capsule())
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 64)
    }

    private func row(for group: PlaybackHistoryGroup) -> TVWallItem {
        let item = group.latest
        var menu: [TVWallCommand] = [
            TVWallCommand(title: item.primaryActionTitle) {
                model.playPlaybackHistoryItem(item)
            },
        ]
        if model.historyNextEpisode(for: item) != nil {
            menu.append(TVWallCommand(title: "播放下一话") {
                model.playHistoryNextEpisode(item)
            })
        }
        if group.hasMultipleEpisodes {
            menu.append(TVWallCommand(title: "查看本番 \(group.episodeCount) 话记录") {
                inspectingSubjectID = group.subjectID
            })
        }
        menu.append(TVWallCommand(title: item.watched ? "标记未看" : "标记已看") {
            model.setPlaybackHistoryWatched(item, watched: !item.watched)
        })
        menu.append(TVWallCommand(title: "查看详情") {
            model.transitionSourceID = nil
            model.pushSubjectRoute(.subject(item.entry.subjectID))
        })
        menu.append(TVWallCommand(
            title: group.hasMultipleEpisodes ? "删除此番全部记录" : "删除本机记录"
        ) {
            pendingDelete = .subject(group)
        })

        let stillURL = model.historyEpisodeStillURL(for: item)
        return TVWallItem(
            id: AppModel.historyRowID(group),
            label: group.accessibilityLabel,
            menu: menu,
            content: { _ in AnyView(HistoryChapterCard(group: group, stillURL: stillURL)) },
            select: { model.playPlaybackHistoryItem(item) }
        )
    }
}

/// One merged show card: 16:9 chapter thumbnail for the latest episode (or a
/// numbered placeholder — a vertical poster is never cropped into a fake still),
/// title, latest chapter, position, multi-episode badge when applicable, and
/// the row's own action.
private struct HistoryChapterCard: View {
    let group: PlaybackHistoryGroup
    var stillURL: URL? = nil
    @Environment(\.isFocused) private var systemFocused
    @Environment(\.dokiCardFocused) private var cardFocused
    @Environment(\.dokiManagedFocus) private var managedFocus
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    private var item: PlaybackHistoryItem { group.latest }
    private var isFocused: Bool { cardFocused || (!managedFocus && systemFocused) }

    private var accent: Color {
        TVDesignTokens.accent(for: colorScheme)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            thumbnail
            VStack(alignment: .leading, spacing: 8) {
                Text(item.title)
                    .font(DokiType.cardTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(item.episodeLine)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                progressLine
                HStack(alignment: .center, spacing: 10) {
                    actionLine
                    Spacer(minLength: 4)
                    if let badge = group.recordCountText {
                        Text(badge)
                            .font(.system(size: 14, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.09), in: Capsule())
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(16)
        .frame(width: 560, height: 232, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(TVDesignTokens.surface1(for: colorScheme, reduceTransparency: reduceTransparency))
        )
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(TVDesignTokens.focusRing(for: colorScheme), lineWidth: 3.5)
            } else {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(TVDesignTokens.specularRim(for: colorScheme), lineWidth: 1)
            }
        }
        .shadow(
            color: TVDesignTokens.focusShadow(for: colorScheme, focused: isFocused),
            radius: isFocused ? 22 : 8,
            y: isFocused ? 10 : 4
        )
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(group.accessibilityLabel))
        .accessibilityValue(Text(item.primaryActionTitle))
    }

    private var thumbnail: some View {
        ZStack(alignment: .bottom) {
            if let stillURL {
                DokiArtworkView(
                    assetName: nil,
                    title: item.episodeLine,
                    accentHex: item.subject?.accentHex ?? "8BB8C8",
                    contentMode: .fill,
                    remoteURL: stillURL,
                    retainWhileLoading: true
                )
            } else {
                ZStack {
                    LinearGradient(
                        colors: [Color(dokiHex: "1C1F2B"), Color(dokiHex: "0F1118")],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    RadialGradient(
                        colors: [DokiTheme.accent(hex: item.subject?.accentHex ?? "FB7299").opacity(0.32), .clear],
                        center: .topLeading,
                        startRadius: 6,
                        endRadius: 170
                    )
                    VStack(spacing: 4) {
                        Text(item.episodeNumber.map { String(format: "%02d", $0) } ?? "EP")
                            .font(.system(size: 42, weight: .black, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.24))
                        Text(item.episodeNumber.map { "第 \($0) 话" } ?? "章节")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.84))
                    }
                }
            }
            if let fraction = item.progressBarFraction {
                DokiEdgeProgressBar(fraction: fraction, tint: TVDesignTokens.accent(for: .dark), height: 4)
            }
            if item.watched {
                Text(item.watchedPending ? "已看 · 待同步" : "已看")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.72), in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(8)
            }
        }
        .frame(width: 224, height: 126)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var progressLine: some View {
        if item.progressBarFraction != nil {
            HStack(spacing: 10) {
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.16)).frame(width: 118, height: 5)
                    Capsule().fill(accent)
                        .frame(width: max(4, 118 * min(max(item.fraction, 0), 1)), height: 5)
                }
                .frame(width: 118, height: 5)
                Text(progressLineText)
                    .font(.system(size: 16, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
        } else {
            Text(item.progressText)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    /// `08:42 / 24:10` without the "看到" prefix: the shorter line keeps the
    /// real position and duration inside a 560pt card instead of truncating.
    private var progressLineText: String {
        PlaybackProgressPolicy.displayTime(item.entry.positionSeconds)
            + " / " + PlaybackProgressPolicy.displayTime(item.entry.durationSeconds)
    }

    private var actionLine: some View {
        HStack(spacing: 8) {
            Image(systemName: item.isResumable ? "play.circle.fill" : "arrow.counterclockwise.circle.fill")
                .font(.system(size: 19, weight: .semibold))
            Text(item.primaryActionTitle)
                .font(.system(size: 18, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(accent)
        .padding(.top, 2)
    }
}

private struct TVPlaybackHistorySubjectSheet: View {
    @Bindable var model: AppModel
    let subjectID: String
    let onDismiss: () -> Void
    @State private var pendingDelete: TVPendingHistoryDelete?

    private var group: PlaybackHistoryGroup? {
        model.playbackHistoryGroups.first { $0.subjectID == subjectID }
    }

    var body: some View {
        SettingsPage(
            title: group?.title ?? "观看记录",
            subtitle: group.map { "共 \($0.episodeCount) 话观看记录，按最近观看排序。" } ?? "记录已清空。",
            footnote: "点按某一话立即播放；删除播放记录不会取消 Bangumi 的已看标记。"
        ) {
            SettingsPanel {
                if let group {
                    SettingsGroup(title: "分集记录") {
                        ForEach(group.episodes) { item in
                            TVHistoryEpisodeSheetRow(
                                item: item,
                                stillURL: model.historyEpisodeStillURL(for: item)
                            ) {
                                onDismiss()
                                model.playPlaybackHistoryItem(item)
                            }
                        }
                    }
                    SettingsGroup(title: "管理") {
                        SettingsActionRow(
                            title: "删除此番全部记录（\(group.episodeCount) 话）",
                            destructive: true,
                            identifier: "history-subject-delete-all"
                        ) {
                            pendingDelete = .subject(group)
                        }
                    }
                } else {
                    SettingsGroup {
                        SettingsNote("该番已没有播放记录。")
                    }
                }
            }
        }
        .confirmationDialog(
            pendingDelete?.dialogTitle ?? "删除这条本机播放记录？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(model.canSyncHistoryDeletion ? "只从此设备移除" : "删除", role: .destructive) {
                performDelete(shared: false)
            }
            if model.canSyncHistoryDeletion {
                Button("从所有同步设备删除", role: .destructive) {
                    performDelete(shared: true)
                }
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("此操作仅影响播放历史。Bangumi 的已看标记会保留。")
        }
        .task { model.preparePlaybackHistoryStills() }
        .onChange(of: group == nil) { _, isEmpty in
            if isEmpty { onDismiss() }
        }
    }

    private func performDelete(shared: Bool) {
        switch pendingDelete {
        case .subject(let group):
            model.removePlaybackHistory(group, shared: shared)
        case .episode(let item):
            model.removePlaybackHistory(item, shared: shared)
        case nil:
            break
        }
        pendingDelete = nil
    }
}

private struct TVHistoryEpisodeSheetRow: View {
    let item: PlaybackHistoryItem
    let stillURL: URL?
    let action: () -> Void
    @Environment(\.isFocused) private var focused

    var body: some View {
        Button(action: action) {
            HStack(spacing: 18) {
                ZStack(alignment: .bottom) {
                    if let stillURL {
                        DokiArtworkView(
                            assetName: nil,
                            title: item.episodeLine,
                            accentHex: item.subject?.accentHex ?? "8BB8C8",
                            contentMode: .fill,
                            remoteURL: stillURL,
                            retainWhileLoading: true
                        )
                    } else {
                        ZStack {
                            LinearGradient(
                                colors: [Color(dokiHex: "1C1F2B"), Color(dokiHex: "0F1118")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            Text(item.episodeNumber.map { String(format: "%02d", $0) } ?? "EP")
                                .font(.system(size: 28, weight: .black, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.45))
                        }
                    }
                    if let fraction = item.progressBarFraction {
                        DokiEdgeProgressBar(fraction: fraction, tint: TVDesignTokens.accent(for: .dark), height: 3.5)
                    }
                }
                .frame(width: 144, height: 81)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                )

                VStack(alignment: .leading, spacing: 6) {
                    Text(item.episodeLine)
                        .font(.system(size: 22, weight: .semibold))
                        .lineLimit(1)
                    Text(item.progressText)
                        .font(.system(size: 17, weight: .medium))
                        .opacity(focused ? 0.78 : 0.65)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10)
        }
        .buttonStyle(SettingsRowButtonStyle())
        .accessibilityIdentifier("history-subject-ep-\(item.entry.episodeID)")
    }
}

private extension PlaybackHistoryItem {
    /// The bar only makes sense for a partially watched chapter; a finished row
    /// shows its finished text without pretending there is remaining time.
    var progressBarFraction: Double? {
        guard !watched, entry.positionSeconds > 0, !entry.isNearEnd else { return nil }
        return fraction
    }
}

/// 管理: explicit per-show or per-record deletion and "clear this TV", both
/// behind the system confirmation dialog. Nothing here touches Bangumi state
/// or service credentials.
struct PlaybackHistoryManageView: View {
    @Bindable var model: AppModel
    @State private var pendingDelete: TVPendingHistoryDelete?
    @State private var confirmClear = false

    private var groups: [PlaybackHistoryGroup] {
        Array(model.playbackHistoryGroups.prefix(80))
    }

    var body: some View {
        SettingsPage(
            title: "管理播放记录",
            subtitle: "只删除这台电视上的播放位置。",
            footnote: "删除不会取消 Bangumi 收藏或已看，也不会改动 TMDB 与弹弹play 配置。"
        ) {
            SettingsPanel {
                SettingsGroup(
                    footer: "\(model.playbackHistoryCountText)。清除后无法恢复；Bangumi 收藏与已看状态不受影响。"
                ) {
                    SettingsActionRow(
                        title: "清除全部本机记录",
                        destructive: true,
                        identifier: "history-clear-all",
                        enabled: !model.playbackHistoryGroups.isEmpty
                    ) {
                        confirmClear = true
                    }
                }
                if groups.isEmpty {
                    SettingsGroup(title: "记录") {
                        SettingsNote("这台电视还没有播放记录。")
                    }
                } else {
                    ForEach(groups) { group in
                        SettingsGroup(
                            title: group.title,
                            footer: group.hasMultipleEpisodes
                                ? "选择单话可单独删除，或直接删除本番全部 \(group.episodeCount) 话记录。"
                                : "选择记录会先询问，再删除。"
                        ) {
                            ForEach(group.episodes) { item in
                                SettingsActionRow(
                                    title: item.episodeLine,
                                    detail: item.progressText,
                                    identifier: "history-manage-\(item.entry.episodeID)"
                                ) {
                                    pendingDelete = .episode(item)
                                }
                            }
                            if group.hasMultipleEpisodes {
                                SettingsActionRow(
                                    title: "删除本番全部 \(group.episodeCount) 话记录",
                                    destructive: true,
                                    identifier: "history-manage-subject-\(group.subjectID)"
                                ) {
                                    pendingDelete = .subject(group)
                                }
                            }
                        }
                    }
                }
            }
        }
        .confirmationDialog(
            pendingDelete?.dialogTitle ?? "删除这条本机播放记录？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(model.canSyncHistoryDeletion ? "只从此设备移除" : "删除", role: .destructive) {
                performPendingDelete(shared: false)
            }
            if model.canSyncHistoryDeletion {
                Button("从所有同步设备删除", role: .destructive) {
                    performPendingDelete(shared: true)
                }
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("此操作仅影响播放历史。Bangumi 的已看标记会保留。")
        }
        .confirmationDialog(
            "清除这台电视的全部本机播放记录？",
            isPresented: $confirmClear,
            titleVisibility: .visible
        ) {
            Button(model.canSyncHistoryDeletion ? "只清除此设备" : "全部清除", role: .destructive) {
                model.clearPlaybackHistory(shared: false)
            }
            if model.canSyncHistoryDeletion {
                Button("清除所有同步设备的记录", role: .destructive) { model.clearPlaybackHistory(shared: true) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清除播放位置后，Bangumi 收藏、已看和服务凭据会保留。")
        }
    }

    private func performPendingDelete(shared: Bool) {
        switch pendingDelete {
        case .subject(let group):
            model.removePlaybackHistory(group, shared: shared)
        case .episode(let item):
            model.removePlaybackHistory(item, shared: shared)
        case nil:
            break
        }
        pendingDelete = nil
    }
}
