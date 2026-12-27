import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// The settings destination. Editorial two-column layout matching SettingsPage:
/// clean title & concise account/app summary on the left (below the top-left
/// navigation chip), custom grouped rows on the right.
struct SettingsView: View {
    @Bindable var model: AppModel
    @FocusState private var focusedRow: String?

    var body: some View {
        SettingsPage(
            title: "设置",
            subtitle: "账号、播放与本机偏好",
            footnote: "\(model.settingsAccountValue) · \(model.settingsAboutValue)"
        ) {
            SettingsPanel {
                SettingsGroup(title: "账号") {
                    SettingsLinkRow(
                        title: "Bangumi 账号",
                        value: model.settingsAccountValue,
                        symbol: "person.badge.key",
                        route: .bangumiAuth
                    )
                    .focused($focusedRow, equals: "Bangumi 账号")
                    SettingsLinkRow(
                        title: "本机数据",
                        value: model.settingsStorageValue,
                        symbol: "internaldrive",
                        route: .storageSettings
                    )
                }
                SettingsGroup(title: "播放") {
                    SettingsDestinationRow(
                        title: "播放与代理",
                        value: model.playbackPreferences.hlsAdFilteringMode.title,
                        detail: "倍速记忆、跳过片头、帧率匹配与 HLS 广告过滤",
                        identifier: "settings-row-播放与代理"
                    ) {
                        PlaybackPreferencesSettingsView(model: model)
                    }
                    SettingsLinkRow(
                        title: "播放历史",
                        value: model.settingsHistoryValue,
                        symbol: "clock.arrow.circlepath",
                        route: .playbackHistory
                    )
                    SettingsLinkRow(
                        title: "播放源",
                        value: model.settingsSourceValue,
                        symbol: "antenna.radiowaves.left.and.right",
                        route: .sourceSettings
                    )
                    SettingsLinkRow(
                        title: "弹幕",
                        value: model.settingsDanmakuValue,
                        symbol: "text.bubble",
                        route: .danmakuSettings
                    )
                    SettingsLinkRow(
                        title: "服务与连接",
                        value: model.servicesConfigurationSummary,
                        symbol: "key.horizontal",
                        route: .integrationSettings
                    )
                }
                SettingsGroup(title: "应用") {
                    SettingsDestinationRow(
                        title: "AI 助手",
                        value: model.settingsAIValue,
                        detail: "模型配置、日文资料翻译、AI 联想搜索与播放器陪看导览",
                        identifier: "settings-row-AI 助手"
                    ) {
                        TVAISettingsView(model: model)
                    }
                    SettingsDestinationRow(
                        title: "手机助手与备份",
                        value: model.webRemoteServerRunning ? "运行中" : "未开启",
                        detail: "手机扫码推送搜索 / 凭据 / 规则，导出恢复完整备份",
                        identifier: "settings-row-手机助手"
                    ) {
                        LANWebRemoteSettingsView(model: model)
                    }
                    SettingsLinkRow(
                        title: "外观",
                        value: model.appearanceMode.title,
                        symbol: "circle.lefthalf.filled",
                        route: .appearanceSettings
                    )
                    SettingsLinkRow(
                        title: "关于 Doki",
                        value: model.settingsAboutValue,
                        symbol: "info.circle",
                        route: .about
                    )
                    SettingsLinkRow(
                        title: "诊断",
                        value: "本机状态",
                        symbol: "stethoscope",
                        route: .diagnostics
                    )
                }
            }
        }
        .defaultFocus($focusedRow, "Bangumi 账号")
        .task { await model.loadOnlineRules() }
    }
}
