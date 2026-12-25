import SwiftUI
import DokiUI
import DokiAppCore

/// Local caches and sync queue. Full JSON backup lives under 手机助手与备份,
/// and playback history management lives under 播放历史 → 管理.
struct StorageSettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        SettingsPage(
            title: "本机数据",
            subtitle: "缓存与待同步队列。",
            footnote: "完整配置备份请在「手机助手与备份」中导出/还原；播放记录请在「播放历史」里管理。"
        ) {
            SettingsPanel {
                SettingsGroup(
                    title: "缓存",
                    footer: "清理缓存不会删除观看记录、追番或账号。"
                ) {
                    SettingsValueRow(
                        title: "图片缓存",
                        value: ByteCountFormatter.string(
                            fromByteCount: Int64(model.artworkCacheBytes),
                            countStyle: .file
                        )
                    )
                    SettingsChoiceLink(
                        title: "图片空间上限",
                        valueText: "\(model.artworkBudgetMB) MB",
                        options: ArtworkCacheBudget.allowedMegabytes.map {
                            SettingsChoice(title: "\($0) MB", value: $0)
                        },
                        selection: $model.artworkBudgetMB
                    )
                    .onChange(of: model.artworkBudgetMB) { _, value in
                        Task { await model.setArtworkBudget(value) }
                    }
                    SettingsActionRow(
                        title: "清理图片缓存",
                        destructive: true,
                        identifier: "clear-artwork-cache"
                    ) {
                        Task { await model.clearArtworkCache() }
                    }
                    SettingsValueRow(
                        title: "接口资料缓存",
                        value: ByteCountFormatter.string(
                            fromByteCount: Int64(model.catalogCacheBytes),
                            countStyle: .file
                        )
                    )
                    SettingsActionRow(
                        title: "清理接口资料缓存",
                        destructive: true,
                        identifier: "clear-catalog-cache"
                    ) {
                        Task { await model.clearCatalogCache() }
                    }
                }

                SettingsGroup(title: "搜索") {
                    SettingsActionRow(
                        title: "清空搜索历史",
                        enabled: !model.searchHistory.isEmpty
                    ) {
                        model.removeSearch(nil)
                    }
                }

                SettingsGroup(
                    title: "同步",
                    footer: "更多同步策略与服务器配置请前往「设置 → 服务与连接 → 进度与偏好同步」。"
                ) {
                    SettingsValueRow(title: "总览", value: model.unifiedSyncOverviewValue)
                    SettingsValueRow(title: "Bangumi", value: model.syncStatus)
                    SettingsActionRow(
                        title: model.isSyncingAll ? "正在同步…" : "立即同步全部",
                        enabled: !model.isSyncingAll && model.isBangumiSignedIn
                    ) {
                        Task { await model.syncAll(trigger: .manual) }
                    }
                }
            }
        }
        .task {
            await model.setArtworkBudget(model.artworkBudgetMB)
            await model.inspectCache()
        }
    }
}
