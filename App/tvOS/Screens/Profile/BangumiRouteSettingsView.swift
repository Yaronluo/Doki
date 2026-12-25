import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Bangumi network route settings on tvOS: cloud acceleration (with official fallback) or direct official.
struct BangumiRouteSettingsView: View {
    @Bindable var model: AppModel
    @State private var customDraft = ""
    @State private var customError: String?
    @State private var isTestingRoute = false
    @State private var routeTestMessage: String?
    @State private var routeTestIsWarning = false
    @State private var routeTestTask: Task<Void, Never>?

    var body: some View {
        SettingsPage(
            title: "Bangumi 网络路线",
            subtitle: "选择优先走云端加速或仅直连 bgm.tv 官方地址。",
            footnote: "不改 Surge / DNS；云端加速仅在异常时自动回退官方直连。"
        ) {
            SettingsPanel {
                SettingsGroup {
                    SettingsChoiceLink(
                        title: "路由策略",
                        valueText: model.bangumiRouteMode.selectionTitle,
                        options: BangumiRouteMode.allCases.map {
                            SettingsChoice(title: $0.selectionTitle, detail: $0.selectionDetail, value: $0)
                        },
                        selection: $model.bangumiRouteMode
                    )
                }
                if model.bangumiRouteMode == .cloud {
                    SettingsGroup(
                        title: "自建加速根域",
                        footer: model.hasBuiltInBangumiRoot
                            ? "需通配映射 *.bgm.tv；留空恢复内置云端加速，不能带端口、路径或 IP。"
                            : "需通配映射 *.bgm.tv；留空直连官方，不能带端口、路径或 IP。"
                    ) {
                        SettingsField(
                            title: nil,
                            placeholder: "例如 bgm.example.com",
                            text: $customDraft,
                            autocapitalization: .none,
                            disableAutocorrection: true
                        )
                        SettingsActionRow(
                            title: "应用加速根域",
                            enabled: !customDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ) {
                            applyCustomRoot()
                        }
                        if !model.bangumiCustomRoot.isEmpty {
                            SettingsActionRow(
                                title: model.hasBuiltInBangumiRoot ? "恢复内置云端加速" : "清除自建加速根域",
                                enabled: true
                            ) {
                                clearCustomRoot()
                            }
                        }
                        if let customError {
                            SettingsNote(customError, isWarning: true, identifier: "route-custom-error")
                        }
                    }
                }
                SettingsGroup(title: "状态") {
                    SettingsValueRow(title: "加速路线", value: model.bangumiAccelerationSummary)
                    SettingsValueRow(title: "当前线路", value: model.bangumiRouteLabel)
                    if let latency = model.bangumiRouteLatencyMilliseconds {
                        SettingsValueRow(title: "上次延迟", value: "\(latency) ms")
                    }
                    SettingsActionRow(
                        title: isTestingRoute ? "正在测试线路…" : "测试线路",
                        symbol: "antenna.radiowaves.left.and.right",
                        identifier: "bangumi-route-test",
                        enabled: !isTestingRoute
                    ) {
                        startRouteTest()
                    }
                    if let routeTestMessage {
                        SettingsNote(
                            routeTestMessage,
                            isWarning: routeTestIsWarning,
                            identifier: "bangumi-route-test-result"
                        )
                    }
                }
            }
        }
        .onAppear { customDraft = model.bangumiCustomRoot }
        .onDisappear { cancelRouteTest() }
        .onChange(of: model.bangumiRouteMode) { _, mode in
            cancelRouteTest()
            routeTestMessage = nil
            routeTestIsWarning = false
            if mode == .cloud { customDraft = model.bangumiCustomRoot }
        }
    }

    private func startRouteTest() {
        cancelRouteTest()
        isTestingRoute = true
        routeTestMessage = nil
        routeTestIsWarning = false
        routeTestTask = Task {
            let result = await model.testBangumiRoute()
            guard !Task.isCancelled, !result.stale else { return }
            routeTestMessage = result.summary
            routeTestIsWarning = !result.succeeded
            isTestingRoute = false
            routeTestTask = nil
        }
    }

    private func cancelRouteTest() {
        routeTestTask?.cancel()
        routeTestTask = nil
        isTestingRoute = false
    }

    private func applyCustomRoot() {
        customError = nil
        guard let root = BangumiRoute.normalizedRoot(customDraft) else {
            customError = "自建地址无效：需要可解析的域名根，不能带端口、路径或 IP。"
            return
        }
        customDraft = root
        cancelRouteTest()
        routeTestMessage = nil
        routeTestIsWarning = false
        model.bangumiCustomRoot = root
        model.bangumiRouteMode = .cloud
        model.showToast("已保存自建加速根域")
    }

    private func clearCustomRoot() {
        customError = nil
        customDraft = ""
        cancelRouteTest()
        routeTestMessage = nil
        routeTestIsWarning = false
        model.bangumiCustomRoot = ""
        model.showToast(model.hasBuiltInBangumiRoot ? "已恢复内置云端加速" : "已清除自建加速根域")
    }
}

extension BangumiRouteMode {
    var selectionTitle: String {
        switch self {
        case .cloud: "云端加速"
        case .official: "官方直连"
        }
    }

    var selectionDetail: String {
        switch self {
        case .cloud: "优先通过内置或自建云端加速访问，仅在云端异常时自动回退官方直连"
        case .official: "所有请求均直连 bgm.tv 官方地址，不使用云端加速"
        }
    }
}
