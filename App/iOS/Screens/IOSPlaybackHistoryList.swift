import SwiftUI
import DokiAppCore
import DokiCore
import DokiUI

struct IOSPlaybackHistoryList<ItemActions: View>: View {
    let model: AppModel
    let onDelete: (PendingPlaybackHistoryDeletion) -> Void
    @ViewBuilder let itemActions: (PlaybackHistoryGroup) -> ItemActions

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @State private var filter: HistoryFilter = .all
    @State private var visibleLimit = 80
    @Environment(\.dokiPushRoute) private var pushRoute
    @State private var expandedSubjectID: String?

    private struct ExpandedSubjectRoute: Identifiable {
        let id: String
    }

    var body: some View {
        let allGroups = model.playbackHistoryGroups
        let filtered = allGroups.filter(filter.includes)
        let featuredID = filter == .all && allGroups.first?.isResumable == true ? allGroups.first?.id : nil
        let groups = PlaybackHistoryGrouping.days(Array(filtered.prefix(visibleLimit)))

        List {
            syncStatus

            if filtered.isEmpty {
                emptyState(hasHistory: !allGroups.isEmpty)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            ForEach(groups, id: \.day) { dayGroup in
                Section {
                    ForEach(dayGroup.items) { showGroup in
                        if showGroup.id == featuredID {
                            featuredRow(showGroup)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 3, leading: 20, bottom: 12, trailing: 20))
                        } else {
                            historyRow(showGroup)
                                .listRowInsets(EdgeInsets(top: 9, leading: 20, bottom: 9, trailing: 14))
                        }
                    }
                } header: {
                    Text(dayGroup.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .textCase(nil)
                }
            }

            if filtered.count > visibleLimit {
                Button("显示更多记录") { visibleLimit += 80 }
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .listSectionSpacing(10)
        .listRowSpacing(0)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) {
            if !allGroups.isEmpty {
                Picker("播放历史筛选", selection: $filter) {
                    ForEach(HistoryFilter.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("history-filter")
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(IOSPalette.background(for: scheme, pureBlack: pureBlack))
            }
        }
        .background(IOSPalette.background(for: scheme, pureBlack: pureBlack).ignoresSafeArea())
        .tint(Color.primary)
        .onChange(of: filter) { _, _ in visibleLimit = 80 }
        .onChange(of: allGroups.map(\.subjectID)) { _, _ in
            model.preparePlaybackHistoryStills()
        }
        .task {
            model.prepareContinueWatchingStills()
            model.preparePlaybackHistoryStills()
        }
        .sheet(
            item: Binding(
                get: { expandedSubjectID.map(ExpandedSubjectRoute.init) },
                set: { expandedSubjectID = $0?.id }
            )
        ) { route in
            IOSPlaybackHistoryEpisodesSheet(
                model: model,
                subjectID: route.id,
                onOpenDetail: { subjectID in
                    expandedSubjectID = nil
                    openDetail(subjectID)
                }
            )
        }
    }

    private func openDetail(_ subjectID: String) {
        if let pushRoute {
            pushRoute(.subject(subjectID))
        } else {
            model.openSubjectFromAnyTab(subjectID)
        }
    }

    @ViewBuilder
    private var syncStatus: some View {
        if model.historyRefreshing || model.accountSessionExpired || model.historyError != nil {
            HStack(spacing: 10) {
                if model.historyRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                    Text("正在同步 Bangumi 收藏与已看…")
                } else if model.accountSessionExpired {
                    Text("Bangumi 登录已失效")
                    Spacer(minLength: 0)
                    NavigationLink("重新登录", value: AppRoute.bangumiAuth)
                } else if let message = model.historyError {
                    Text(message)
                    Spacer(minLength: 0)
                    Button("重试") {
                        Task { await model.refreshPlaybackHistory(force: true) }
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.primary)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .accessibilityIdentifier("history-sync-status")
        }
    }

    @ViewBuilder
    private func emptyState(hasHistory: Bool) -> some View {
        if hasHistory {
            ContentUnavailableView(filter.emptyTitle, systemImage: filter.symbol)
        } else {
            ContentUnavailableView {
                Label("暂无播放历史", systemImage: "clock")
            } description: {
                Text(model.playbackHistoryEmptyMessage)
            } actions: {
                Button("去发现页找番") { model.selectedTab = .discover }
            }
        }
    }

    private func featuredRow(_ group: PlaybackHistoryGroup) -> some View {
        let item = group.latest
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                model.playPlaybackHistoryItem(item)
            } label: {
                thumbnail(item)
                    .overlay(alignment: .bottom) {
                        GeometryReader { geometry in
                            Rectangle()
                                .fill(IOSPalette.accent)
                                .frame(width: geometry.size.width * item.fraction)
                        }
                        .frame(height: 3)
                        .background(.black.opacity(0.45))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)

            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.title3.bold())
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    chapterLine(item)
                    HStack(spacing: 8) {
                        Text(remainingText(item))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if group.hasMultipleEpisodes {
                            episodeCountPill(group)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 4) {
                    Button {
                        model.playPlaybackHistoryItem(item)
                    } label: {
                        Text("继续")
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(IOSPalette.primaryCTABackground(for: scheme))
                    .foregroundStyle(scheme == .dark ? .black : .white)
                    .accessibilityLabel("继续播放\(item.title)")
                    .accessibilityIdentifier("history-play-\(item.id)")
                    rowMenu(group)
                }
            }
        }
        .listRowBackground(Color.clear)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("history-featured-\(group.subjectID)")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            deleteAction(group)
        }
    }

    private func historyRow(_ group: PlaybackHistoryGroup) -> some View {
        let item = group.latest
        let thumbnailWidth: CGFloat = typeSize.isAccessibilitySize ? 76 : 104
        return HStack(spacing: 4) {
            HStack(spacing: 12) {
                Button {
                    model.playPlaybackHistoryItem(item)
                } label: {
                    thumbnail(item)
                        .frame(width: thumbnailWidth)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Button {
                        model.playPlaybackHistoryItem(item)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            chapterLine(item)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(item.primaryActionTitle)
                    .accessibilityIdentifier("history-play-\(item.id)")

                    HStack(spacing: 6) {
                        progressLine(item)
                        if group.hasMultipleEpisodes {
                            episodeCountPill(group)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            rowMenu(group)
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + thumbnailWidth + 12 }
        .listRowBackground(Color.clear)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("history-item-\(group.subjectID)")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            deleteAction(group)
        }
    }

    private func episodeCountPill(_ group: PlaybackHistoryGroup) -> some View {
        Button {
            expandedSubjectID = group.subjectID
        } label: {
            HStack(spacing: 2) {
                Text("共 \(group.episodeCount) 话")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.secondary.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
        .tint(.secondary)
        .accessibilityLabel("查看\(group.title)的共 \(group.episodeCount) 话观看记录")
        .accessibilityIdentifier("history-expand-\(group.subjectID)")
    }

    private func rowMenu(_ group: PlaybackHistoryGroup) -> some View {
        let item = group.latest
        return Menu {
            if group.hasMultipleEpisodes {
                Button {
                    expandedSubjectID = group.subjectID
                } label: {
                    Label("查看 \(group.episodeCount) 话记录", systemImage: "list.bullet")
                }
            }
            Button {
                openDetail(item.entry.subjectID)
            } label: {
                Label("作品详情", systemImage: "info.circle")
            }
            itemActions(group)
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .tint(.secondary)
        .accessibilityLabel("\(item.title)的更多操作")
        .accessibilityIdentifier("history-actions-\(group.subjectID)")
    }

    private func deleteAction(_ group: PlaybackHistoryGroup) -> some View {
        Button(role: .destructive) {
            onDelete(.subject(group))
        } label: {
            Label("删除", systemImage: "trash")
        }
        .tint(.red)
    }

    private func thumbnail(_ item: PlaybackHistoryItem) -> some View {
        let episodeStill = model.historyEpisodeStillURL(for: item)
        let wideURL = isFilm(item) ? item.subject.flatMap { model.wideArtworkState(for: $0).previewURL } : nil
        let url = episodeStill ?? wideURL

        return Rectangle()
            .fill(.secondary.opacity(0.10))
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                if let url {
                    DokiArtworkView(
                        assetName: nil,
                        title: "",
                        accentHex: item.subject?.accentHex ?? "737380",
                        remoteURL: url,
                        retainWhileLoading: true,
                        pixelLimit: DirectTMDBClient.episodeStillPixelLimit
                    )
                } else {
                    Image(systemName: isFilm(item) ? "film" : "rectangle.stack")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .clipped()
            .task(id: item.entry.subjectID) { model.restoreEpisodeStills(item.entry.subjectID) }
            .task(id: isFilm(item) ? "\(item.entry.subjectID)|\(model.wideArtworkTriggerKey(for: item.entry.subjectID))" : "") {
                guard isFilm(item), let subject = item.subject else { return }
                await model.prepareWideArtwork(subject.id)
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func chapterLine(_ item: PlaybackHistoryItem) -> some View {
        if !isFilm(item) {
            Text(item.episodeTitle == item.title
                 ? item.episodeNumber.map { "第 \($0) 话" } ?? "章节"
                 : item.episodeLine)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
        }
    }

    private func progressLine(_ item: PlaybackHistoryItem) -> some View {
        Group {
            switch item.primaryAction {
            case .resume:
                Text("看到 \(PlaybackProgressPolicy.displayTime(item.entry.positionSeconds))")
                    .monospacedDigit()
            case .rewatch:
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(item.watchedPending ? .orange : .green)
                    Text(item.watchedPending ? "已看 · 待同步" : item.watched ? "已看" : "已看完")
                }
            case .restart:
                Text("从头播放")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func remainingText(_ item: PlaybackHistoryItem) -> String {
        let seconds = item.entry.durationSeconds - item.entry.positionSeconds
        guard seconds.isFinite, seconds > 0 else {
            return "看到 " + PlaybackProgressPolicy.displayTime(item.entry.positionSeconds)
        }
        if seconds < 60 { return "还剩不到 1 分钟" }
        return "还剩约 \((seconds / 60).formatted(.number.precision(.fractionLength(0)))) 分钟"
    }

    private func isFilm(_ item: PlaybackHistoryItem) -> Bool {
        guard let format = item.subject?.season else { return false }
        return ["剧场版", "映画", "Movie"].contains(format)
    }
}

private struct IOSPlaybackHistoryEpisodesSheet: View {
    let model: AppModel
    let subjectID: String
    let onOpenDetail: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: PendingPlaybackHistoryDeletion?

    private static let dateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    private var group: PlaybackHistoryGroup? {
        model.playbackHistoryGroups.first { $0.subjectID == subjectID }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let group {
                    List {
                        Section {
                            ForEach(group.episodes) { item in
                                HStack(spacing: 12) {
                                    Button {
                                        dismiss()
                                        model.playPlaybackHistoryItem(item)
                                    } label: {
                                        HStack(spacing: 12) {
                                            episodeSheetThumbnail(item)
                                                .frame(width: 88)
                                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(item.episodeLine)
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(2)
                                                HStack(spacing: 6) {
                                                    if item.watched {
                                                        Image(systemName: "checkmark.circle.fill")
                                                            .font(.caption2)
                                                            .foregroundStyle(item.watchedPending ? .orange : .green)
                                                    }
                                                    Text(item.progressText)
                                                        .font(.caption.monospacedDigit())
                                                        .foregroundStyle(.secondary)
                                                    Text("·")
                                                        .foregroundStyle(.tertiary)
                                                    Text(Self.dateTimeFormatter.string(from: item.entry.updatedAt))
                                                        .font(.caption.monospacedDigit())
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    Menu {
                                        Button {
                                            dismiss()
                                            model.playPlaybackHistoryItem(item)
                                        } label: {
                                            Label(item.primaryActionTitle, systemImage: "play.fill")
                                        }
                                        Button {
                                            model.setPlaybackHistoryWatched(item, watched: !item.watched)
                                        } label: {
                                            Label(
                                                item.watched ? "标为未看" : "标为已看",
                                                systemImage: item.watched ? "eye.slash" : "checkmark.circle"
                                            )
                                        }
                                        Divider()
                                        Button(role: .destructive) {
                                            pendingDelete = .episode(item)
                                        } label: {
                                            Label("仅删除这一话记录", systemImage: "trash")
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis")
                                            .foregroundStyle(.secondary)
                                            .frame(width: 36, height: 36)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.borderless)
                                    .tint(.secondary)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        pendingDelete = .episode(item)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                    .tint(.red)
                                }
                            }
                        } header: {
                            Text("按最近观看排序（共 \(group.episodeCount) 话）")
                                .textCase(nil)
                        }

                        Section {
                            Button {
                                dismiss()
                                Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(260))
                                    onOpenDetail(group.subjectID)
                                }
                            } label: {
                                Label("前往作品详情", systemImage: "info.circle")
                            }

                            Button(role: .destructive) {
                                pendingDelete = .subject(group)
                            } label: {
                                Label("删除此番全部记录（\(group.episodeCount) 话）", systemImage: "trash")
                            }
                        }
                    }
                    .navigationTitle(group.title)
                } else {
                    ContentUnavailableView("记录已清空", systemImage: "clock")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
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
        }
        .tint(Color.primary)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task { model.preparePlaybackHistoryStills() }
        .onChange(of: group == nil) { _, isEmpty in
            if isEmpty { dismiss() }
        }
    }

    private func episodeSheetThumbnail(_ item: PlaybackHistoryItem) -> some View {
        let wideURL = item.subject.flatMap { model.wideArtworkState(for: $0).previewURL }
        let url = model.historyEpisodeStillURL(for: item) ?? wideURL
        return Rectangle()
            .fill(.secondary.opacity(0.10))
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                if let url {
                    DokiArtworkView(
                        assetName: nil,
                        title: "",
                        accentHex: item.subject?.accentHex ?? "737380",
                        remoteURL: url,
                        retainWhileLoading: true,
                        pixelLimit: DirectTMDBClient.episodeStillPixelLimit
                    )
                } else {
                    Text(item.episodeNumber.map { String(format: "%02d", $0) } ?? "EP")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .bottom) {
                if item.isResumable {
                    GeometryReader { geometry in
                        Rectangle()
                            .fill(IOSPalette.accent)
                            .frame(width: geometry.size.width * item.fraction)
                    }
                    .frame(height: 2.5)
                    .background(.black.opacity(0.45))
                }
            }
            .clipped()
            .task(id: "\(item.entry.subjectID)|\(model.wideArtworkTriggerKey(for: item.entry.subjectID))") {
                guard let subject = item.subject else { return }
                await model.prepareWideArtwork(subject.id)
            }
            .accessibilityHidden(true)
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

private enum HistoryFilter: CaseIterable {
    case all, resumable, completed

    var title: String {
        switch self {
        case .all: "全部"
        case .resumable: "可续播"
        case .completed: "已看"
        }
    }

    var emptyTitle: String {
        switch self {
        case .all: "暂无播放历史"
        case .resumable: "暂无可续播记录"
        case .completed: "暂无已看记录"
        }
    }

    var symbol: String {
        switch self {
        case .all: "clock"
        case .resumable: "play.circle"
        case .completed: "checkmark.circle"
        }
    }

    func includes(_ group: PlaybackHistoryGroup) -> Bool {
        switch self {
        case .all: true
        case .resumable: group.isResumable
        case .completed: group.latest.primaryAction == .rewatch
        }
    }
}
