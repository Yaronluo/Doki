import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

enum MacPlaybackHistoryFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case resumable
    case watched

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "全部"
        case .resumable: "可续播"
        case .watched: "已看"
        }
    }

    func includes(_ item: PlaybackHistoryItem) -> Bool {
        switch self {
        case .all: true
        case .resumable: item.isResumable
        case .watched: item.watched || item.entry.isNearEnd
        }
    }

    func includes(_ group: PlaybackHistoryGroup) -> Bool {
        switch self {
        case .all: true
        case .resumable: group.isResumable
        case .watched: group.isWatchedOrNearEnd
        }
    }

    var emptyTitle: String {
        switch self {
        case .all: "暂无播放历史"
        case .resumable: "没有待续播分集"
        case .watched: "还没有已看记录"
        }
    }

    var emptySystemImage: String {
        switch self {
        case .all: "clock"
        case .resumable: "play.circle"
        case .watched: "checkmark.circle"
        }
    }
}

private enum MacPendingHistoryDelete: Equatable {
    case subject(PlaybackHistoryGroup)
    case episode(PlaybackHistoryItem)

    var dialogTitle: String {
        switch self {
        case .subject(let group):
            if group.hasMultipleEpisodes {
                return "删除《\(group.title)》的全部 \(group.episodeCount) 条播放记录？"
            }
            return "删除这条播放记录？"
        case .episode(let item):
            return "删除「\(item.episodeLine)」的播放记录？"
        }
    }
}

/// Dedicated macOS Playback History screen:
/// - Standard opaque window toolbar (fixes back button overlapping title)
/// - Segmented filter (`全部 / 可续播 / 已看`) + Sync + Clear menu
/// - Globally merged per-subject entries (one card per show, latest episode on top)
/// - Featured 16:9 resume hero card for the most recent resumable show
/// - Inline expandable older episodes for shows with multiple recorded chapters
struct MacPlaybackHistoryView: View {
    @Bindable var model: AppModel

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    @State private var filter: MacPlaybackHistoryFilter = .all
    @State private var visibleLimit = 80
    @State private var expandedSubjects: Set<String>
    @State private var pendingDelete: MacPendingHistoryDelete?
    @State private var confirmClear = false
    @State private var confirmClearShared = false
    @Namespace private var historyFilterNamespace

    init(model: AppModel, initialExpandedSubjects: Set<String> = []) {
        self.model = model
        self._expandedSubjects = State(initialValue: initialExpandedSubjects)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    private var allGroups: [PlaybackHistoryGroup] {
        model.playbackHistoryGroups
    }

    private var filteredGroups: [PlaybackHistoryGroup] {
        allGroups.filter(filter.includes)
    }

    private var featuredGroup: PlaybackHistoryGroup? {
        guard filter == .all || filter == .resumable else {
            return nil
        }
        return filteredGroups.first(where: \.isResumable)
    }

    private var listGroups: [PlaybackHistoryGroup] {
        let sliced = Array(filteredGroups.prefix(visibleLimit))
        guard let featuredID = featuredGroup?.id else { return sliced }
        return sliced.filter { $0.id != featuredID }
    }

    private var groups: [(day: Date, title: String, items: [PlaybackHistoryGroup])] {
        PlaybackHistoryGrouping.days(listGroups)
    }

    private func toggleExpanded(_ subjectID: String) {
        withAnimation(reduceMotion ? nil : MacMotion.snappy) {
            if expandedSubjects.contains(subjectID) {
                expandedSubjects.remove(subjectID)
            } else {
                expandedSubjects.insert(subjectID)
            }
        }
    }

    private func formatSubEpisodeTime(_ date: Date, relativeTo latestDate: Date) -> String {
        if Calendar.current.isDate(date, inSameDayAs: latestDate) {
            return Self.timeFormatter.string(from: date)
        }
        return Self.dateTimeFormatter.string(from: date)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                headerStrip

                if let error = model.historyError, !error.isEmpty {
                    errorBanner(error)
                }

                if filteredGroups.isEmpty {
                    emptyStateView(hasAnyHistory: !allGroups.isEmpty)
                } else {
                    if let featured = featuredGroup {
                        featuredResumeCard(featured)
                    }

                    ForEach(groups, id: \.day) { group in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text(group.title)
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("\(group.items.count)")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(
                                        MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                                        in: Capsule()
                                    )
                            }
                            .padding(.top, 4)

                            VStack(spacing: 10) {
                                ForEach(group.items) { showGroup in
                                    let latest = showGroup.latest
                                    MacPlaybackHistoryRow(
                                        group: showGroup,
                                        model: model,
                                        timeText: Self.timeFormatter.string(from: latest.entry.updatedAt),
                                        isExpanded: expandedSubjects.contains(showGroup.subjectID),
                                        onToggleExpand: { toggleExpanded(showGroup.subjectID) },
                                        formatSubTime: { formatSubEpisodeTime($0, relativeTo: latest.entry.updatedAt) },
                                        onPlay: { model.playPlaybackHistoryItem(latest) },
                                        onPlayNext: model.historyNextEpisode(for: latest) != nil
                                            ? { model.playHistoryNextEpisode(latest) }
                                            : nil,
                                        onToggleWatched: {
                                            model.setPlaybackHistoryWatched(latest, watched: !latest.watched)
                                        },
                                        onDeleteGroup: { pendingDelete = .subject(showGroup) },
                                        onDeleteEpisode: { pendingDelete = .episode($0) }
                                    )
                                }
                            }
                        }
                    }

                    if filteredGroups.count > visibleLimit {
                        HStack {
                            Spacer()
                            Button("显示更多记录") {
                                visibleLimit += 80
                            }
                            .buttonStyle(MacGlassPillButtonStyle(height: 36, horizontalPadding: 20))
                            Spacer()
                        }
                        .padding(.top, 6)
                    }
                }
            }
            .frame(maxWidth: 1040, alignment: .leading)
            .padding(.horizontal, MacDesignTokens.horizontalInset)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity)
        }
        .macPreserveScrollOffset()
        .dokiScrollActivity()
        .background {
            MacAmbientHeaderBackdrop(
                subject: allGroups.first?.latest.subject,
                bloomHeight: 260,
                lightStrength: 0.18,
                darkStrength: 0.36
            )
        }
        .macPageChrome(.standard(title: "播放历史"))
        .accessibilityIdentifier("history-root")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await model.refreshPlaybackHistory(force: true) }
                } label: {
                    if model.historyRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("立即同步", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(model.historyRefreshing)
                .help("立即同步播放历史与已看状态")

                Menu {
                    Button {
                        Task { await model.refreshPlaybackHistory(force: true) }
                    } label: {
                        Label("立即同步", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.historyRefreshing)

                    Divider()

                    Button(role: .destructive) {
                        confirmClear = true
                    } label: {
                        Label("清除全部本机记录", systemImage: "trash")
                    }
                    .disabled(allGroups.isEmpty)

                    if model.canSyncHistoryDeletion {
                        Button(role: .destructive) {
                            confirmClearShared = true
                        } label: {
                            Label("清除所有同步设备记录", systemImage: "trash.slash")
                        }
                        .disabled(allGroups.isEmpty)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityIdentifier("history-more-menu")
            }
        }
        .onChange(of: filter) { _, _ in visibleLimit = 80 }
        .onChange(of: allGroups.map(\.subjectID)) { _, _ in
            model.preparePlaybackHistoryStills()
        }
        .task {
            model.prepareContinueWatchingStills()
            model.preparePlaybackHistoryStills()
            await model.refreshPlaybackHistory()
            model.preparePlaybackHistoryStills()
        }
        .confirmationDialog(
            pendingDelete?.dialogTitle ?? "删除这条播放记录？",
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
            Button("取消", role: .cancel) {
                pendingDelete = nil
            }
        } message: {
            Text("只影响播放历史；Bangumi 的已看标记会保留。")
        }
        .confirmationDialog(
            "清除全部本机播放记录？",
            isPresented: $confirmClear,
            titleVisibility: .visible
        ) {
            Button(model.canSyncHistoryDeletion ? "只清除此设备" : "全部清除", role: .destructive) {
                model.clearPlaybackHistory(shared: false)
            }
            if model.canSyncHistoryDeletion {
                Button("清除所有同步设备的记录", role: .destructive) {
                    model.clearPlaybackHistory(shared: true)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清除播放位置后，Bangumi 收藏、已看和服务凭据会保留。")
        }
        .confirmationDialog(
            "清除所有同步设备的播放记录？",
            isPresented: $confirmClearShared,
            titleVisibility: .visible
        ) {
            Button("清除所有同步设备的记录", role: .destructive) {
                model.clearPlaybackHistory(shared: true)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("其他设备上的续播位置也会被清除；Bangumi 收藏与已看状态不受影响。")
        }
    }

    private func performPendingDelete(shared: Bool) {
        switch pendingDelete {
        case .subject(let group):
            expandedSubjects.remove(group.subjectID)
            model.removePlaybackHistory(group, shared: shared)
        case .episode(let item):
            model.removePlaybackHistory(item, shared: shared)
        case nil:
            break
        }
        pendingDelete = nil
    }

    // MARK: - Header & Status

    private var headerStrip: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("播放历史")
                    .font(.system(size: 26, weight: .bold))
                    .tracking(-0.4)
                Text("\(model.playbackHistoryCountText) · \(model.playbackHistoryStatusText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)

            HStack(spacing: 6) {
                ForEach(MacPlaybackHistoryFilter.allCases) { option in
                    let selected = filter == option
                    let count = allGroups.filter(option.includes).count
                    Button {
                        withAnimation(reduceMotion ? nil : MacMotion.snappy) {
                            filter = option
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(option.title)
                                .font(.subheadline.weight(selected ? .semibold : .medium))
                            Text("\(count)")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .contentTransition(.numericText())
                                .foregroundStyle(selected ? MacDesignTokens.ctaText(for: scheme).opacity(0.80) : .secondary)
                        }
                        .foregroundStyle(selected ? MacDesignTokens.ctaText(for: scheme) : .primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background {
                            ZStack {
                                Capsule().fill(MacDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency))
                                if selected {
                                    Capsule()
                                        .fill(MacDesignTokens.ctaFill(for: scheme))
                                        .matchedGeometryEffect(id: "mac-history-filter-selection", in: historyFilterNamespace)
                                }
                            }
                        }
                        .overlay {
                            if !selected {
                                Capsule().strokeBorder(MacDesignTokens.hairline(for: scheme), lineWidth: 0.75)
                            }
                        }
                    }
                    .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
                }
            }
            .accessibilityIdentifier("history-filter")
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
            Spacer()
            Button("重试") {
                Task { await model.refreshPlaybackHistory(force: true) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(scheme == .dark ? 0.16 : 0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.32), lineWidth: 0.75)
        }
    }

    // MARK: - Featured Resume Hero Card

    private func featuredResumeCard(_ group: PlaybackHistoryGroup) -> some View {
        let item = group.latest
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let stillURL = resolvedStillURL(for: item)
        let isExpanded = group.hasMultipleEpisodes && expandedSubjects.contains(group.subjectID)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 20) {
                Button {
                    model.playPlaybackHistoryItem(item)
                } label: {
                    MacStillThumb(
                        title: item.title,
                        accentHex: item.subject?.accentHex ?? "2A2E3B",
                        stillURL: stillURL,
                        posterFallbackURL: item.posterURL,
                        posterAsset: item.subject?.backdropAsset ?? item.subject?.posterAsset,
                        episodeNumber: item.episodeNumber,
                        width: 288,
                        height: 162,
                        cornerRadius: 12,
                        progressFraction: item.fraction,
                        showPlayBadgeOnHover: true,
                        isHovering: false
                    )
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(MacDesignTokens.accent(for: scheme))
                            .frame(width: 6, height: 6)
                        Text("最近续播")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(Self.timeFormatter.string(from: item.entry.updatedAt))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Text(item.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    Text(item.episodeLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        Text(item.progressText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if let collection = item.collectionTitle {
                            Text(collection)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(
                                    MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                                    in: Capsule()
                                )
                        }
                        if group.hasMultipleEpisodes {
                            MacHistoryEpisodeCountPill(
                                count: group.episodeCount,
                                isExpanded: isExpanded,
                                scheme: scheme,
                                reduceTransparency: reduceTransparency
                            ) {
                                toggleExpanded(group.subjectID)
                            }
                            .accessibilityIdentifier("history-expand-\(group.subjectID)")
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            model.playPlaybackHistoryItem(item)
                        } label: {
                            Label(item.primaryActionTitle, systemImage: "play.fill")
                        }
                        .buttonStyle(MacPrimaryCTAButtonStyle(height: 36, horizontalPadding: 18))
                        .accessibilityIdentifier("history-play-\(item.id)")

                        NavigationLink(value: AppRoute.subject(item.entry.subjectID)) {
                            Label("作品详情", systemImage: "info.circle")
                        }
                        .buttonStyle(MacGlassPillButtonStyle(height: 36, horizontalPadding: 14))
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if isExpanded {
                Divider()
                    .padding(.top, 14)
                    .padding(.bottom, 8)

                VStack(alignment: .leading, spacing: 4) {
                    Text("更早的观看记录")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 2)

                    ForEach(group.olderEpisodes) { subItem in
                        MacPlaybackHistorySubRow(
                            item: subItem,
                            stillURL: resolvedStillURL(for: subItem),
                            timeText: formatSubEpisodeTime(subItem.entry.updatedAt, relativeTo: item.entry.updatedAt),
                            onPlay: { model.playPlaybackHistoryItem(subItem) },
                            onToggleWatched: { model.setPlaybackHistoryWatched(subItem, watched: !subItem.watched) },
                            onDelete: { pendingDelete = .episode(subItem) }
                        )
                    }
                }
            }
        }
        .padding(16)
        .background(
            MacDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency),
            in: shape
        )
        .overlay {
            shape.strokeBorder(MacDesignTokens.hairline(for: scheme), lineWidth: 0.75)
        }
        .contextMenu {
            historyContextMenu(group)
        }
        .accessibilityIdentifier("history-item-\(group.subjectID)")
    }

    private func resolvedStillURL(for item: PlaybackHistoryItem) -> URL? {
        model.historyEpisodeStillURL(for: item)
    }

    @ViewBuilder
    private func historyContextMenu(_ group: PlaybackHistoryGroup) -> some View {
        let item = group.latest
        Button {
            model.playPlaybackHistoryItem(item)
        } label: {
            Label(item.primaryActionTitle, systemImage: "play.fill")
        }
        if model.historyNextEpisode(for: item) != nil {
            Button {
                model.playHistoryNextEpisode(item)
            } label: {
                Label("播放下一话", systemImage: "forward.end.fill")
            }
        }
        Button {
            model.setPlaybackHistoryWatched(item, watched: !item.watched)
        } label: {
            Label(item.watched ? "标为未看" : "标为已看", systemImage: item.watched ? "eye.slash" : "checkmark.circle")
        }
        if group.hasMultipleEpisodes {
            let expanded = expandedSubjects.contains(group.subjectID)
            Button {
                toggleExpanded(group.subjectID)
            } label: {
                Label(
                    expanded ? "收起更早记录" : "展开更早 \(group.olderEpisodes.count) 话",
                    systemImage: expanded ? "chevron.up" : "chevron.down"
                )
            }
        }
        Divider()
        Button(role: .destructive) {
            pendingDelete = .subject(group)
        } label: {
            Label(
                group.hasMultipleEpisodes ? "删除此番全部记录（\(group.episodeCount) 话）" : "删除记录",
                systemImage: "trash"
            )
        }
    }

    // MARK: - Empty State

    private func emptyStateView(hasAnyHistory: Bool) -> some View {
        VStack(spacing: 14) {
            Image(systemName: hasAnyHistory ? filter.emptySystemImage : "clock")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.secondary)
            Text(hasAnyHistory ? filter.emptyTitle : "暂无播放历史")
                .font(.title3.weight(.semibold))
            Text(hasAnyHistory ? "切换顶部分类可查看其他记录。" : model.playbackHistoryEmptyMessage)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)

            if !hasAnyHistory {
                Button("去发现页找番") {
                    model.selectedTab = .discover
                }
                .buttonStyle(MacPrimaryCTAButtonStyle(height: 36, horizontalPadding: 18))
                .padding(.top, 4)
            } else {
                Button("查看全部记录") {
                    filter = .all
                }
                .buttonStyle(MacGlassPillButtonStyle(height: 34, horizontalPadding: 16))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
        .padding(.horizontal, 24)
        .background(
            MacDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency),
            in: RoundedRectangle(cornerRadius: MacDesignTokens.cardRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: MacDesignTokens.cardRadius, style: .continuous)
                .strokeBorder(MacDesignTokens.hairline(for: scheme), lineWidth: 0.75)
        }
    }
}

// MARK: - Episode Count Disclosure Pill

private struct MacHistoryEpisodeCountPill: View {
    let count: Int
    let isExpanded: Bool
    let scheme: ColorScheme
    let reduceTransparency: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text("共 \(count) 话")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
            }
            .foregroundStyle(isExpanded ? MacDesignTokens.accent(for: scheme) : .secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(
                MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(MacDesignTokens.hairline(for: scheme), lineWidth: 0.6)
            }
        }
        .buttonStyle(.plain)
        .help(isExpanded ? "收起更早的观看记录" : "展开查看该番共 \(count) 话观看记录")
    }
}

// MARK: - Spacious Cinema History Row

private struct MacPlaybackHistoryRow: View {
    let group: PlaybackHistoryGroup
    @Bindable var model: AppModel
    let timeText: String
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let formatSubTime: (Date) -> String
    let onPlay: () -> Void
    let onPlayNext: (() -> Void)?
    let onToggleWatched: () -> Void
    let onDeleteGroup: () -> Void
    let onDeleteEpisode: (PlaybackHistoryItem) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var item: PlaybackHistoryItem { group.latest }

    private var stillURL: URL? {
        model.historyEpisodeStillURL(for: item)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Button(action: onPlay) {
                    MacStillThumb(
                        title: item.title,
                        accentHex: item.subject?.accentHex ?? "2A2E3B",
                        stillURL: stillURL,
                        posterFallbackURL: item.posterURL,
                        posterAsset: item.subject?.backdropAsset ?? item.subject?.posterAsset,
                        episodeNumber: item.episodeNumber,
                        width: 148,
                        height: 83,
                        cornerRadius: 9,
                        progressFraction: item.isResumable ? item.fraction : nil,
                        showPlayBadgeOnHover: true,
                        isHovering: hovering,
                        isWatched: item.watched
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.primaryActionTitle)
                .accessibilityIdentifier("history-play-\(item.id)")

                VStack(alignment: .leading, spacing: 5) {
                    NavigationLink(value: AppRoute.subject(item.entry.subjectID)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Text(item.episodeLine)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 8) {
                        if item.watched {
                            Label(item.watchedPending ? "已看 · 待同步" : "已看", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(item.watchedPending ? Color.orange : MacDesignTokens.live(for: scheme))
                        } else {
                            Text(item.progressText)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        if let collection = item.collectionTitle {
                            Text(collection)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                                    in: Capsule()
                                )
                        }

                        if group.hasMultipleEpisodes {
                            MacHistoryEpisodeCountPill(
                                count: group.episodeCount,
                                isExpanded: isExpanded,
                                scheme: scheme,
                                reduceTransparency: reduceTransparency,
                                action: onToggleExpand
                            )
                            .accessibilityIdentifier("history-expand-\(group.subjectID)")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 10) {
                    if hovering {
                        Button(action: onPlay) {
                            Image(systemName: item.isResumable ? "play.fill" : "arrow.counterclockwise")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(MacDesignTokens.ctaText(for: scheme))
                                .frame(width: 30, height: 30)
                                .background(MacDesignTokens.ctaFill(for: scheme), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help(item.primaryActionTitle)

                        Menu {
                            rowMenuItems
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 28, height: 28)
                                .background(
                                    MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                                    in: Circle()
                                )
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }

                    Text(timeText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .frame(width: 40, alignment: .trailing)
                }
            }

            if isExpanded && group.hasMultipleEpisodes {
                Divider()
                    .padding(.top, 10)
                    .padding(.bottom, 6)

                VStack(alignment: .leading, spacing: 3) {
                    Text("更早的观看记录")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 2)

                    ForEach(group.olderEpisodes) { subItem in
                        MacPlaybackHistorySubRow(
                            item: subItem,
                            stillURL: model.historyEpisodeStillURL(for: subItem),
                            timeText: formatSubTime(subItem.entry.updatedAt),
                            onPlay: { model.playPlaybackHistoryItem(subItem) },
                            onToggleWatched: { model.setPlaybackHistoryWatched(subItem, watched: !subItem.watched) },
                            onDelete: { onDeleteEpisode(subItem) }
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            hovering
                ? MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency)
                : MacDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency),
            in: shape
        )
        .overlay {
            shape.strokeBorder(
                MacDesignTokens.hairline(for: scheme, hovering: hovering),
                lineWidth: hovering ? 0.9 : 0.6
            )
        }
        .macDebouncedHover(isHovering: $hovering)
        .contextMenu {
            rowMenuItems
        }
        .accessibilityIdentifier("history-item-\(group.subjectID)")
    }

    @ViewBuilder
    private var rowMenuItems: some View {
        Button(action: onPlay) {
            Label(item.primaryActionTitle, systemImage: "play.fill")
        }
        if let onPlayNext {
            Button(action: onPlayNext) {
                Label("播放下一话", systemImage: "forward.end.fill")
            }
        }
        Button(action: onToggleWatched) {
            Label(item.watched ? "标为未看" : "标为已看", systemImage: item.watched ? "eye.slash" : "checkmark.circle")
        }
        if group.hasMultipleEpisodes {
            Button(action: onToggleExpand) {
                Label(
                    isExpanded ? "收起更早记录" : "展开更早 \(group.olderEpisodes.count) 话",
                    systemImage: isExpanded ? "chevron.up" : "chevron.down"
                )
            }
        }
        Divider()
        Button(role: .destructive, action: onDeleteGroup) {
            Label(
                group.hasMultipleEpisodes ? "删除此番全部记录（\(group.episodeCount) 话）" : "删除记录",
                systemImage: "trash"
            )
        }
    }
}

// MARK: - Expanded Older Episode Sub-Row

private struct MacPlaybackHistorySubRow: View {
    let item: PlaybackHistoryItem
    let stillURL: URL?
    let timeText: String
    let onPlay: () -> Void
    let onToggleWatched: () -> Void
    let onDelete: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPlay) {
                HStack(spacing: 12) {
                    MacStillThumb(
                        title: item.title,
                        accentHex: item.subject?.accentHex ?? "2A2E3B",
                        stillURL: stillURL,
                        posterFallbackURL: item.posterURL,
                        posterAsset: item.subject?.backdropAsset ?? item.subject?.posterAsset,
                        episodeNumber: item.episodeNumber,
                        width: 96,
                        height: 54,
                        cornerRadius: 7,
                        progressFraction: item.isResumable ? item.fraction : nil,
                        showPlayBadgeOnHover: true,
                        isHovering: hovering,
                        isWatched: item.watched
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.episodeLine)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            if item.watched {
                                Label(item.watchedPending ? "已看 · 待同步" : "已看", systemImage: "checkmark.circle.fill")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(item.watchedPending ? Color.orange : MacDesignTokens.live(for: scheme))
                            } else {
                                Text(item.progressText)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if hovering {
                Menu {
                    Button(action: onPlay) {
                        Label(item.primaryActionTitle, systemImage: "play.fill")
                    }
                    Button(action: onToggleWatched) {
                        Label(item.watched ? "标为未看" : "标为已看", systemImage: item.watched ? "eye.slash" : "checkmark.circle")
                    }
                    Divider()
                    Button(role: .destructive, action: onDelete) {
                        Label("仅删除这一话记录", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                            in: Circle()
                        )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            Text(timeText)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
                .fixedSize()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            hovering ? Color.primary.opacity(scheme == .dark ? 0.06 : 0.04) : .clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .macDebouncedHover(isHovering: $hovering)
        .contextMenu {
            Button(action: onPlay) {
                Label(item.primaryActionTitle, systemImage: "play.fill")
            }
            Button(action: onToggleWatched) {
                Label(item.watched ? "标为未看" : "标为已看", systemImage: item.watched ? "eye.slash" : "checkmark.circle")
            }
            Divider()
            Button(role: .destructive, action: onDelete) {
                Label("仅删除这一话记录", systemImage: "trash")
            }
        }
        .accessibilityIdentifier("history-subitem-\(item.id)")
    }
}
