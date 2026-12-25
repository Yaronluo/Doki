import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

enum PendingPlaybackHistoryDeletion: Equatable {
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

struct SharedPlaybackHistoryView: View {
    @Bindable var model: AppModel
    @State private var pendingDelete: PendingPlaybackHistoryDeletion?
    @State private var confirmClear = false
    @State private var confirmClearShared = false
    @State private var visibleLimit = 80

    private var allGroups: [PlaybackHistoryGroup] {
        model.playbackHistoryGroups
    }

    private var visibleGroups: [PlaybackHistoryGroup] {
        Array(allGroups.prefix(visibleLimit))
    }

    private var groups: [(day: Date, title: String, items: [PlaybackHistoryGroup])] {
        PlaybackHistoryGrouping.days(visibleGroups)
    }

    private var historyList: some View {
        #if os(iOS)
        IOSPlaybackHistoryList(model: model, onDelete: { pendingDelete = $0 }) { group in
            historyActions(group, includePlayback: false)
        }
        #else
        List {
            Section {
                historyHeader
            }

            if let error = model.historyError, !error.isEmpty {
                Section {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            if allGroups.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("暂无播放历史", systemImage: "clock")
                    } description: {
                        Text(model.playbackHistoryEmptyMessage)
                    } actions: {
                        Button("去发现页找番") {
                            model.selectedTab = .discover
                        }
                    }
                }
            } else {
                ForEach(groups, id: \.day) { group in
                    Section(group.title) {
                        ForEach(group.items) { showGroup in
                            historyRow(showGroup)
                        }
                    }
                }

                if allGroups.count > visibleLimit {
                    Section {
                        Button("显示更多记录") {
                            visibleLimit += 80
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                }
            }
        }
        #endif
    }

    var body: some View {
        historyList
        .navigationTitle("播放历史")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        #endif
        .accessibilityIdentifier("history-root")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    #if os(iOS)
                    Section {
                        syncButton
                    } header: {
                        Text(model.playbackHistoryStatusText)
                    }
                    #else
                    syncButton
                    #endif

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
        .task {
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
            model.removePlaybackHistory(group, shared: shared)
        case .episode(let item):
            model.removePlaybackHistory(item, shared: shared)
        case nil:
            break
        }
        pendingDelete = nil
    }

    private var syncButton: some View {
        Button {
            Task { await model.refreshPlaybackHistory(force: true) }
        } label: {
            Label("立即同步", systemImage: "arrow.clockwise")
        }
        .disabled(model.historyRefreshing)
    }

    private var historyHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(model.playbackHistoryCountText)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                if model.historyRefreshing {
                    ProgressView()
                        .controlSize(.small)
                }
                Button {
                    Task { await model.refreshPlaybackHistory(force: true) }
                } label: {
                    Text("立即同步")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .disabled(model.historyRefreshing)
            }
            Text(model.playbackHistoryStatusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func historyRow(_ group: PlaybackHistoryGroup) -> some View {
        let item = group.latest
        HStack(spacing: 12) {
            Button {
                model.playPlaybackHistoryItem(item)
            } label: {
                Image(systemName: item.isResumable ? "play.circle.fill" : "arrow.counterclockwise.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(item.primaryActionTitle)
            .accessibilityIdentifier("history-play-\(item.id)")

            DokiArtworkView(
                assetName: nil,
                title: item.title,
                accentHex: item.subject?.accentHex ?? "2A2A32",
                remoteURL: item.posterURL,
                retainWhileLoading: true,
                pixelLimit: 180
            )
            .frame(width: 44, height: 62)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            NavigationLink(value: AppRoute.subject(item.entry.subjectID)) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Text(item.episodeLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(item.progressText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if let badge = group.recordCountText {
                            Text(badge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(.secondary.opacity(0.12), in: Capsule())
                        }
                        if let collection = item.collectionTitle {
                            Text(collection)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(.secondary.opacity(0.12), in: Capsule())
                        }
                        if item.watchedPending {
                            Text("待同步")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .contextMenu {
            historyActions(group)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                pendingDelete = .subject(group)
            } label: {
                Label("删除", systemImage: "trash")
            }
            .tint(.red)
        }
        .accessibilityIdentifier("history-item-\(group.subjectID)")
    }

    @ViewBuilder
    private func historyActions(_ group: PlaybackHistoryGroup, includePlayback: Bool = true) -> some View {
        let item = group.latest
        if includePlayback {
            Button {
                model.playPlaybackHistoryItem(item)
            } label: {
                Label(item.primaryActionTitle, systemImage: "play.fill")
            }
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
}
