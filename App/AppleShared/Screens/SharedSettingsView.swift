import SwiftUI
import DokiCore
import DokiAppCore

struct SharedSettingsView: View {
    @Bindable var model: AppModel

    private var offlinePacksSummary: String {
        _ = model.offlinePackRevision
        let count = model.listedOfflinePacks().count
        return count == 0 ? "未安装" : "\(count) 个"
    }

    private var integrationSummary: String {
        if model.tmdbConfigurationState == .builtIn && model.danmakuConfigurationState == .builtIn {
            return "已内置"
        }
        if model.tmdbConfigurationState.isConfigured && model.danmakuConfigurationState.isConfigured {
            return "已配置"
        }
        return "按需配置"
    }

    var body: some View {
        Form {
            Section("账号与服务") {
                NavigationLink(value: AppRoute.bangumiAuth) {
                    LabeledContent("Bangumi", value: model.settingsAccountValue)
                }
                .accessibilityIdentifier("settings-bangumi")
                NavigationLink(value: AppRoute.integrationSettings) {
                    LabeledContent(
                        "服务与凭据",
                        value: integrationSummary
                    )
                }
                .accessibilityIdentifier("settings-integration")
                NavigationLink(value: AppRoute.aiSettings) {
                    LabeledContent("看板娘", value: model.settingsAIValue)
                }
                .accessibilityIdentifier("settings-ai")
            }
            Section("播放与弹幕") {
                NavigationLink(value: AppRoute.sourceSettings) {
                    LabeledContent("片源与播放策略", value: model.settingsSourceValue)
                }
                .accessibilityIdentifier("settings-sources")
                NavigationLink(value: AppRoute.danmakuSettings) {
                    LabeledContent("弹幕设置", value: model.settingsDanmakuValue)
                }
                .accessibilityIdentifier("settings-danmaku")
            }
            Section("外观") {
                Picker("外观模式", selection: $model.appearanceMode) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                #if os(iOS)
                .pickerStyle(.navigationLink)
                #else
                .pickerStyle(.segmented)
                #endif
                Toggle("纯黑深色", isOn: $model.pureBlackDark)
                Picker("视觉效果", selection: $model.visualEffectsLevel) {
                    ForEach(DokiVisualEffectsLevel.allCases, id: \.self) { level in
                        Text(level.title).tag(level)
                    }
                }
                Picker("加载动效", selection: $model.loadingAnimationStyle) {
                    ForEach(DokiLoadingAnimationStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .accessibilityIdentifier("settings-loading-animation")
            }
            Section("同步") {
                NavigationLink(value: AppRoute.progressSyncSettings) {
                    LabeledContent("同步中心", value: model.unifiedSyncOverviewValue)
                }
                .accessibilityIdentifier("settings-progress-sync")
            }
            Section("数据与诊断") {
                NavigationLink(value: AppRoute.playbackHistory) {
                    LabeledContent("播放历史", value: model.settingsHistoryValue)
                }
                .accessibilityIdentifier("settings-history")
                NavigationLink(value: AppRoute.offlinePacks) {
                    LabeledContent("离线缓存", value: offlinePacksSummary)
                }
                .accessibilityIdentifier("settings-offline")
                NavigationLink(value: AppRoute.storageSettings) {
                    LabeledContent("备份、缓存与诊断", value: "图片缓存 \(model.artworkBudgetMB) MB")
                }
                .accessibilityIdentifier("settings-storage")
            }
            #if os(iOS)
            Section("提醒与通知") {
                NavigationLink(value: AppRoute.notificationSettings) {
                    LabeledContent("通知权限与开播提醒", value: model.settingsReminderValue)
                }
                .accessibilityIdentifier("settings-notifications")
            }
            #endif
            Section("关于") {
                NavigationLink(value: AppRoute.about) {
                    LabeledContent("版本", value: model.settingsAboutValue)
                }
                .accessibilityIdentifier("settings-about")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("设置")
        .accessibilityIdentifier("settings-root")
        .sharedBrowseDestinations(model: model)
    }
}

struct SharedAboutView: View {
    @Bindable var model: AppModel

    private var platformName: String {
        #if os(iOS)
        "iOS"
        #elseif os(macOS)
        "macOS"
        #else
        "Doki"
        #endif
    }

    var body: some View {
        Form {
            Section("版本") {
                LabeledContent("Doki", value: model.appVersion)
                    .accessibilityIdentifier("about-version")
                LabeledContent("平台", value: platformName)
            }
            Section("数据与署名") {
                Text("条目与封面来自 Bangumi；TMDB 为可选图片增强。")
                Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
                Text("弹幕网络：弹弹play（dandanplay.com）。")
                Text("放送时刻：bgmlist；搜索别名与作品元数据：bangumi-data（CC BY 4.0）。")
                Text("HTML 解析：SwiftSoup（MIT）。")
                NavigationLink(value: AppRoute.licenses) {
                    LabeledContent("开源许可与 NOTICE", value: "查看")
                }
                .accessibilityIdentifier("about-licenses")
            }
            .accessibilityIdentifier("about-data-sources")
            Section("边界") {
                Text("目录可浏览不代表当前有可播放片源；播放以当前集检测为准。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("关于")
        .accessibilityIdentifier("about-root")
    }
}
