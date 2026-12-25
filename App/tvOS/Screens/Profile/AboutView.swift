import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

struct AboutView: View {
    @Bindable var model: AppModel

    var body: some View {
        SettingsPage(
            title: "关于 Doki",
            subtitle: "Apple TV 上的番剧浏览与播放。",
            footnote: model.usesFixtures ? "当前为自造演示数据。" : nil
        ) {
            SettingsPanel {
                SettingsGroup(title: "版本") {
                    SettingsValueRow(title: "版本", value: model.appVersion)
                    SettingsValueRow(title: "平台", value: "tvOS · 独立 App")
                }
                SettingsGroup(title: "本版范围") {
                    SettingsNote("日常使用不依赖 Hub 或另一台电脑。")
                    SettingsNote("支持 Apple TV、iPhone 与 Mac 多端进度与偏好同步。")
                    SettingsNote("目录可浏览不代表有可播放片源。")
                }
                SettingsGroup(title: "署名") {
                    SettingsNote("条目与封面来自 Bangumi；TMDB 为可选补图。")
                    Image("tmdb-logo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 200, height: 26)
                        .accessibilityLabel("The Movie Database")
                    SettingsNote("This product uses the TMDB API but is not endorsed or certified by TMDB.")
                    SettingsNote("弹幕网络：弹弹play（dandanplay.com）。")
                    SettingsNote("放送时刻：bgmlist；搜索别名与作品元数据：bangumi-data（CC BY 4.0）。")
                    SettingsNote("HTML 解析：SwiftSoup（MIT）。")
                }
                SettingsGroup(title: "许可") {
                    SettingsDestinationRow(
                        title: "开源许可与 NOTICE",
                        value: "查看",
                        detail: "SwiftSoup、bgmlist、bangumi-data（含搜索别名）、TMDB、弹弹play"
                    ) {
                        TVLicensesView()
                    }
                    .accessibilityIdentifier("about-licenses")
                }
            }
        }
    }
}

struct TVLicensesView: View {
    private let rows: [(String, String, String)] = [
        ("SwiftSoup", "MIT", "HTML/CSS 解析"),
        ("bangumi-data", "CC BY 4.0", "放送、作品元数据与搜索别名"),
        ("bgmlist", "CC BY 4.0", "每季放送时刻"),
        ("Bangumi", "站点条款", "条目与收藏基准"),
        ("TMDB", "TMDB API Terms", "可选图片增强"),
        ("弹弹play", "开放弹幕网络条款", "弹幕拉取与匹配"),
    ]

    var body: some View {
        SettingsPage(
            title: "开源许可",
            subtitle: "第三方组件与数据来源。",
            footnote: "完整许可见仓库根目录 NOTICE.md；不包含账号凭据或密钥。"
        ) {
            SettingsPanel {
                SettingsGroup(title: "第三方组件与数据") {
                    ForEach(rows, id: \.0) { row in
                        SettingsValueRow(title: row.0, value: "\(row.1) · \(row.2)")
                    }
                }
            }
        }
    }
}

struct DiagnosticsView: View {
    @Bindable var model: AppModel

    var body: some View {
        SettingsPage(
            title: "诊断",
            subtitle: "只读本机状态，不含密钥或签名 URL。"
        ) {
            SettingsPanel {
                SettingsGroup(title: "运行") {
                    SettingsDestinationRow(
                        title: "播放诊断时间线",
                        value: "\(model.playbackDiagnostics.count) 条",
                        detail: "找源、403 自动修复与广告过滤事件"
                    ) {
                        PlaybackDiagnosticsSettingsView(model: model)
                    }
                    SettingsValueRow(title: "版本", value: model.appVersion)
                    SettingsValueRow(title: "系统", value: ProcessInfo.processInfo.operatingSystemVersionString)
                    SettingsValueRow(title: "目标", value: targetName)
                    SettingsValueRow(title: "账号", value: model.isBangumiSignedIn ? "已登录" : "未登录")
                    SettingsValueRow(title: "资料线路", value: model.bangumiRouteLabel)
                    SettingsValueRow(
                        title: "线路耗时",
                        value: model.bangumiRouteLatencyMilliseconds.map { "\($0) ms" } ?? "尚未请求"
                    )
                    SettingsValueRow(
                        title: "样片",
                        value: model.demoMediaURL == nil ? "缺失" : "已打包"
                    )
                }
                SettingsGroup(title: "内容") {
                    SettingsValueRow(
                        title: "条目",
                        value: "\(model.usesFixtures ? model.library.subjects.count : model.catalogSubjects.count)"
                    )
                    SettingsValueRow(
                        title: "续播",
                        value: "\(model.progress.positions.count) 集"
                    )
                    SettingsValueRow(
                        title: "规则",
                        value: OnlineSourceSites.summary(model.onlineRules.map(\.name))
                    )
                    SettingsValueRow(
                        title: "弹幕",
                        value: model.danmakuPreferences.enabled ? "开启" : "关闭"
                    )
                    SettingsValueRow(
                        title: "已确认匹配",
                        value: "\(model.danmakuMappings.values.filter(\.confirmed).count) 集"
                    )
                }
                SettingsGroup {
                    SettingsNote("此页不发起 Bangumi、TMDB 或弹弹play 请求。")
                }
            }
        }
    }

    private var targetName: String {
        #if targetEnvironment(simulator)
        "模拟器"
        #else
        "Apple TV"
        #endif
    }
}
