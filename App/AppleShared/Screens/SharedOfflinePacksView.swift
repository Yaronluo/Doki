import SwiftUI
import DokiCore
import DokiAppCore

typealias DokiPlayStartedHandler = @MainActor @Sendable () -> Void

private struct DokiOnPlayStartedKey: EnvironmentKey {
    static let defaultValue: DokiPlayStartedHandler? = nil
}

extension EnvironmentValues {
    var dokiOnPlayStarted: DokiPlayStartedHandler? {
        get { self[DokiOnPlayStartedKey.self] }
        set { self[DokiOnPlayStartedKey.self] = newValue }
    }
}

struct SharedOfflinePacksView: View {
    @Bindable var model: AppModel
    var onPlayStarted: DokiPlayStartedHandler? = nil
    @Environment(\.dokiOnPlayStarted) private var envOnPlayStarted

    @State private var packs: [OfflinePackManifest] = []
    @State private var errorMessage: String?
    @State private var pendingDeletePack: OfflinePackManifest?

    private var totalBytes: Int64 {
        packs.reduce(0) { $0 + max(0, $1.byteCount) }
    }

    var body: some View {
        List {
            #if DEBUG
            Section {
                Button("安装 DemoMedia 离线演示包") {
                    installDemo()
                }
                .accessibilityIdentifier("offline-install-demo")
            } footer: {
                Text("支持 MP4 / 去广告 HLS（自动剥离伪装 TS 头）及弹幕快照离线打包，可在条目详情页缓存任意分集。")
            }
            #endif

            if !model.activeOfflineDownloads.isEmpty {
                Section {
                    ForEach(Array(model.activeOfflineDownloads).sorted(), id: \.self) { episodeID in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(model.episode(id: episodeID)?.title.isEmpty == false
                                    ? model.episode(id: episodeID)!.title
                                    : "分集 \(episodeID)")
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Button("取消", role: .destructive) {
                                    model.cancelOfflineDownload(episodeID: episodeID)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityIdentifier("offline-cancel-\(episodeID)")
                            }
                            ProgressView(value: model.offlineDownloadProgress[episodeID] ?? 0.05)
                        }
                        .padding(.vertical, 4)
                    }
                    if model.activeOfflineDownloads.count > 1 {
                        Button("取消全部缓存", role: .destructive) {
                            model.cancelAllOfflineDownloads()
                        }
                        .accessibilityIdentifier("offline-cancel-all")
                    }
                } header: {
                    Text("正在缓存")
                }
            }

            Section(packs.isEmpty ? "已安装" : "已安装（共 \(packs.count) 个 · \(byteLabel(totalBytes))）") {
                if packs.isEmpty {
                    Text("暂无离线包")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("offline-empty")
                } else {
                    ForEach(packs) { pack in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(pack.subjectTitle)
                                    .font(.body.weight(.medium))
                                Spacer()
                                Text(pack.mediaKind == "hls" ? "HLS 离线" : "MP4")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.secondary.opacity(0.16), in: Capsule())
                            }
                            Text("\(EpisodeDisplayFormatter.shortLabel(sort: pack.displaySort)) · \(byteLabel(pack.byteCount))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 16) {
                                Button("播放") {
                                    startOfflinePlayback(pack)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityIdentifier("offline-play-\(pack.id)")
                                Spacer()
                                Button("删除", role: .destructive) {
                                    pendingDeletePack = pack
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("offline-error")
                }
            }
        }
        .navigationTitle("离线缓存")
        .accessibilityIdentifier("offline-packs-root")
        .onAppear(perform: reload)
        .onChange(of: model.offlinePackRevision) { _, _ in reload() }
        .confirmationDialog(
            "删除离线包？",
            isPresented: Binding(
                get: { pendingDeletePack != nil },
                set: { if !$0 { pendingDeletePack = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let pack = pendingDeletePack { remove(pack) }
                pendingDeletePack = nil
            }
            Button("取消", role: .cancel) { pendingDeletePack = nil }
        } message: {
            Text("只删除本机离线视频与弹幕快照，不影响观看记录、Bangumi 收藏或已下载的其他分集。")
        }
    }

    private func reload() {
        model.invalidateOfflinePackCache()
        packs = model.listedOfflinePacks()
    }

    private func startOfflinePlayback(_ pack: OfflinePackManifest) {
        onPlayStarted?()
        envOnPlayStarted?()
        model.playOfflinePack(pack)
    }

    private func installDemo() {
        errorMessage = nil
        do {
            _ = try model.installDemoOfflinePack()
            reload()
        } catch {
            errorMessage = (error as? any LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func remove(_ pack: OfflinePackManifest) {
        do {
            try model.removeOfflinePack(id: pack.id)
            reload()
        } catch {
            errorMessage = (error as? any LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func byteLabel(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
