import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// 播放源: one row per rule with its own enable state. Observed playback
/// results live on the source detail page and never turn a source off alone.
struct SourceSettingsView: View {
    @Bindable var model: AppModel

    private var summary: String {
        OnlineSourceSites.summary(model.onlineRules.map(\.name))
    }

    private var subscriptionValue: String {
        if model.sourceSubscriptions.isEmpty {
            return "尚未添加"
        }
        let enabledCount = model.sourceSubscriptions.filter(\.enabled).count
        return "\(enabledCount)/\(model.sourceSubscriptions.count) 个订阅"
    }

    var body: some View {
        SettingsPage(
            title: "播放源",
            subtitle: model.onlineRules.isEmpty ? "尚未添加片源订阅" : summary,
            footnote: "Doki 不内置片源，能否播放以当前集检测为准。"
        ) {
            SettingsPanel {
                SettingsGroup(
                    title: "聚合订阅",
                    footer: "支持 Doki、Kazumi（含 index.json 规则仓）、Animeko / MajoSissi 与苹果 CMS（TVBox / LibreTV），自动跳过 BT/RSS；开启同步后可由手机或 Mac 自动同步。"
                ) {
                    SettingsNavRow(
                        title: "管理片源订阅",
                        value: subscriptionValue,
                        identifier: "sources-subscription",
                        route: .sourceSubscription
                    )
                }
                SettingsGroup(
                    title: "源列表",
                    footer: "一次失败不会自动停用。"
                ) {
                    if model.onlineRules.isEmpty {
                        SettingsNote(
                            model.sourceError ?? "还没有片源规则。请进入上方「管理片源订阅」粘贴聚合链接，或通过 SyncServer 从手机/Mac 同步。",
                            isWarning: model.sourceError != nil,
                            identifier: "sources-empty"
                        )
                    } else {
                        ForEach(model.orderedOnlineRules) { rule in
                            SettingsNavRow(
                                title: rule.name,
                                value: model.isOnlineRuleEnabled(rule.id) ? "已启用" : "已停用",
                                detail: rule.supported ? nil : "格式待适配",
                                identifier: "sources-row-\(rule.id)",
                                route: .sourceDetail(rule.id)
                            )
                        }
                    }
                }
            }
        }
        .task { await model.loadOnlineRules() }
    }
}

struct SourceDetailView: View {
    @Bindable var model: AppModel
    let ruleID: String
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    private var isCustomRule: Bool {
        model.customOnlineRules.contains { $0.id == ruleID }
    }

    private var rule: OnlineSourceRule? {
        model.onlineRules.first { $0.id == ruleID }
    }

    private var observation: SourceObservation {
        SourceObservation(health: model.sourceHealth[ruleID])
    }

    private var tierLabel: String {
        switch rule?.arguments.tier {
        case .some(let tier) where tier <= 0: "高清优先"
        case .some(let tier) where tier >= 2: "备选兜底"
        default: "标准"
        }
    }

    var body: some View {
        SettingsPage(
            title: rule?.name ?? "来源",
            subtitle: "启停由你决定；观测只是本机结果。",
            footnote: "有实播记录也不代表全站可播。"
        ) {
            SettingsPanel {
                SettingsGroup {
                    SettingsToggleRow(
                        title: "启用此来源",
                        isOn: Binding(
                            get: { model.isOnlineRuleEnabled(ruleID) },
                            set: { model.setOnlineRule(ruleID, enabled: $0) }
                        ),
                        identifier: "source-enabled-toggle"
                    )
                    if let rule, !rule.supported {
                        SettingsNote("格式尚未适配，菜单中会标为不受支持。", isWarning: true)
                    }
                }
                SettingsGroup(title: "观测记录") {
                    if observation.isEmpty {
                        SettingsNote(SourceObservation.emptyMessage, identifier: "source-observation-empty")
                    } else {
                        ForEach(observation.entries) { entry in
                            SettingsValueRow(title: entry.title, value: entry.value, isWarning: entry.isFailure)
                        }
                    }
                }
                SettingsGroup(title: "规则") {
                    SettingsValueRow(title: "站点", value: OnlineSourceSites.siteName(rule?.name ?? ruleID))
                    SettingsValueRow(title: "推荐等级", value: tierLabel)
                    SettingsValueRow(title: "解析类型", value: rule?.factoryId ?? "未知")
                    SettingsValueRow(title: "规则版本", value: rule.map { "v\($0.version)" } ?? "未知")
                    SettingsActionRow(title: "上移默认优先级") {
                        model.moveOnlineRule(id: ruleID, offset: -1)
                        model.showToast("已上移片源优先级")
                    }
                    SettingsActionRow(title: "下移默认优先级") {
                        model.moveOnlineRule(id: ruleID, offset: 1)
                        model.showToast("已下移片源优先级")
                    }
                    if isCustomRule {
                        SettingsActionRow(
                            title: "删除自定义规则",
                            identifier: "source-delete-custom"
                        ) {
                            confirmDelete = true
                        }
                    }
                    SettingsActionRow(title: "运行搜索测试探针（测试标题：葬送的芙莉莲）") {
                        Task { @MainActor in
                            guard let rule else { return }
                            do {
                                let started = Date()
                                let hits = try await model.onlineSource.search("葬送的芙莉莲", rule: rule, forceRefresh: true)
                                let ms = Int(Date().timeIntervalSince(started) * 1000)
                                model.appendDiagnostic(
                                    stage: "probe-test",
                                    sourceName: rule.name,
                                    message: "搜索探针返回 \(hits.count) 条（\(ms) ms）"
                                )
                                model.showToast("\(rule.name)：命中 \(hits.count) 条结果（\(ms) ms）")
                            } catch {
                                model.appendDiagnostic(
                                    stage: "probe-test",
                                    sourceName: rule.name,
                                    message: "搜索探针失败：\(error.localizedDescription)",
                                    isError: true
                                )
                                model.showToast("探针失败：\(error.localizedDescription)")
                            }
                        }
                    }
                }
            }
        }
        .confirmationDialog("删除自定义规则？", isPresented: $confirmDelete) {
            Button("删除", role: .destructive) {
                model.removeCustomOnlineRule(id: ruleID)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除导入的自定义规则；维护源和已安装的离线包不受影响。")
        }
    }
}

struct MaintainedSourceSubscriptionView: View {
    @Bindable var model: AppModel
    @State private var address = ""
    @State private var customRuleJSON = ""
    @State private var saving = false
    @State private var error: String?
    @State private var preview: SourceSubscriptionPreview?
    @State private var pendingDeleteSub: SourceSubscription?
    @State private var updateTask: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsPage(
            title: "片源订阅",
            subtitle: model.sourceSubscriptions.isEmpty
                ? "粘贴聚合链接添加在线片源，或通过同步自动获取。"
                : "已配置 \(model.sourceSubscriptions.count) 个订阅 · \(model.onlineRules.count) 条可用规则。",
            footnote: "更新失败会保留上次成功的缓存规则与启停状态。"
        ) {
            SettingsPanel {
                SettingsGroup(
                    title: "已添加订阅（\(model.sourceSubscriptions.count)）",
                    footer: "可用 iPhone 远程键盘直接粘贴长链接，或在手机/Mac 添加后经 SyncServer 自动同步到电视。"
                ) {
                    if model.sourceSubscriptions.isEmpty {
                        SettingsNote("尚未添加片源订阅。Doki 不内置片源站点。", identifier: "source-subscriptions-empty")
                    } else {
                        ForEach(model.sourceSubscriptions) { sub in
                            let count = model.rules(forSubscription: sub.id).count
                            SettingsToggleRow(
                                title: sub.isBuiltInDefault ? "\(sub.name)（默认）" : sub.name,
                                isOn: Binding(
                                    get: { sub.enabled },
                                    set: { model.setSourceSubscription(id: sub.id, enabled: $0) }
                                ),
                                identifier: "source-subscription-toggle-\(sub.id)"
                            )
                            SettingsValueRow(
                                title: "状态",
                                value: sub.lastError.map { "失败：\($0)" }
                                    ?? ("\(count) 条可用" + (sub.skippedSummary.map { " · \($0)" } ?? "")),
                                isWarning: sub.lastError != nil
                            )
                            SettingsActionRow(title: "刷新「\(sub.name)」") {
                                Task {
                                    do {
                                        let refreshed = try await model.refreshSourceSubscription(id: sub.id)
                                        model.showToast("已刷新：\(refreshed.name)（\(model.rules(forSubscription: refreshed.id).count) 条可用）")
                                    } catch {
                                        self.error = (error as? any LocalizedError)?.errorDescription ?? error.localizedDescription
                                    }
                                }
                            }
                            SettingsActionRow(title: "删除「\(sub.name)」") {
                                pendingDeleteSub = sub
                            }
                        }

                        SettingsActionRow(title: model.isRefreshingSourceSubscriptions ? "正在全部刷新…" : "全部刷新订阅") {
                            Task {
                                let result = await model.refreshAllSourceSubscriptions()
                                model.showToast("刷新完成：成功 \(result.updated) 个，失败 \(result.failed) 个")
                            }
                        }
                    }

                    if model.hasDismissedBuiltInDefaultSubscription {
                        SettingsActionRow(title: "恢复默认聚合订阅") {
                            if model.restoreBuiltInDefaultSubscriptionIfAvailable() {
                                Task {
                                    _ = await model.refreshAllSourceSubscriptions()
                                    model.showToast("已恢复默认聚合订阅")
                                }
                            }
                        }
                    }
                }

                SettingsGroup(
                    title: "添加聚合订阅链接",
                    footer: "支持 Doki、Kazumi（含 index.json 规则仓）、Animeko / MajoSissi 与苹果 CMS（TVBox / LibreTV），自动跳过 BT/RSS；仅接受公开 HTTPS。"
                ) {
                    SettingsField(
                        title: nil,
                        placeholder: "公开 HTTPS 聚合链接（.json）",
                        text: $address,
                        identifier: "source-subscription-address",
                        autocapitalization: .none,
                        disableAutocorrection: true
                    )
                    if saving {
                        SettingsRowChrome {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text("正在解析订阅…")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("source-subscription-busy")
                    }
                    if let error {
                        SettingsNote(error, isWarning: true, identifier: "source-subscription-error")
                    }
                    if let preview {
                        SettingsValueRow(title: "预览名称", value: preview.suggestedName)
                        SettingsValueRow(
                            title: "电视可用在线源",
                            value: "\(preview.platformSupportedCount) 条"
                        )
                        if let skipped = preview.report.skippedSummary {
                            SettingsNote(skipped)
                        }
                        SettingsActionRow(
                            title: preview.alreadySubscribed ? "确认更新此订阅" : "确认添加到电视",
                            identifier: "source-subscription-confirm-add"
                        ) {
                            let sub = model.commitSourceSubscription(preview)
                            self.preview = nil
                            self.address = ""
                            self.error = nil
                            model.showToast("已添加订阅：\(sub.name)")
                        }
                    }
                    SettingsActionRow(
                        title: saving ? "取消解析" : "获取并预览",
                        identifier: "source-subscription-save"
                    ) {
                        saving ? cancel() : start()
                    }
                }

                SettingsGroup(
                    title: "选源偏好",
                    footer: "自动选源时按偏好对候选线路加权排序。"
                ) {
                    SettingsChoiceLink(
                        title: "自动选源分辨率偏好",
                        valueText: model.sourceSelectionPreferences.resolution.title,
                        options: SourceResolutionPreference.allCases.map {
                            SettingsChoice(title: $0.title, value: $0)
                        },
                        selection: $model.sourceSelectionPreferences.resolution
                    )
                    SettingsChoiceLink(
                        title: "线路字幕 / 配音偏好",
                        valueText: model.sourceSelectionPreferences.channel.title,
                        options: SourceChannelPreference.allCases.map {
                            SettingsChoice(title: $0.title, value: $0)
                        },
                        selection: $model.sourceSelectionPreferences.channel
                    )
                    SettingsToggleRow(
                        title: "记住手动选源线路",
                        isOn: $model.rememberManualSelection
                    )
                }

                SettingsGroup(
                    title: "单条 / 多条自定义规则 JSON 导入",
                    footer: "支持单条规则对象、规则数组、Doki 目录或 Animeko JSON。"
                ) {
                    SettingsField(
                        title: "规则 JSON",
                        placeholder: "{ \"factoryId\": \"web-selector\", ... }",
                        text: $customRuleJSON,
                        autocapitalization: .none,
                        disableAutocorrection: true
                    )
                    SettingsActionRow(
                        title: "导入自定义规则 JSON",
                        enabled: !customRuleJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
                        do {
                            let report = try model.importCustomOnlineRules(from: Data(customRuleJSON.utf8))
                            customRuleJSON = ""
                            error = nil
                            model.showToast("已导入自定义片源规则：新增 \(report.added) 条、更新 \(report.updated) 条")
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }
            }
        }
        .confirmationDialog(
            "删除片源订阅？",
            isPresented: Binding(
                get: { pendingDeleteSub != nil },
                set: { if !$0 { pendingDeleteSub = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let sub = pendingDeleteSub {
                    model.removeSourceSubscription(id: sub.id)
                    model.showToast("已删除订阅：\(sub.name)")
                }
                pendingDeleteSub = nil
            }
            Button("取消", role: .cancel) { pendingDeleteSub = nil }
        } message: {
            Text("将移除该订阅链接及本机缓存规则；其他订阅与手动规则不受影响。")
        }
        .onAppear {
            #if DEBUG
            if model.usesFixtures,
               ProcessInfo.processInfo.arguments.contains("--demo-maintenance-invalid") {
                address = "http://invalid.example/catalog.json"
            }
            #endif
        }
        .onDisappear {
            updateTask?.cancel()
            updateTask = nil
        }
    }

    private func start() {
        error = nil
        preview = nil
        saving = true
        updateTask?.cancel()
        let input = address
        updateTask = Task {
            do {
                let result = try await model.previewSourceSubscription(input)
                try Task.checkCancellation()
                saving = false
                preview = result
            } catch is CancellationError {
                saving = false
            } catch {
                saving = false
                self.error = (error as? any LocalizedError)?.errorDescription
                    ?? "订阅链接无法解析，已保留原有订阅。"
            }
        }
    }

    private func cancel() {
        updateTask?.cancel()
        updateTask = nil
        saving = false
        error = nil
    }
}

struct TVDeepLinkSubscriptionConfirmView: View {
    @Bindable var model: AppModel
    let pending: PendingSourceSubscription
    @Environment(\.dismiss) private var dismiss
    @State private var loading = true
    @State private var preview: SourceSubscriptionPreview?
    @State private var error: String?

    var body: some View {
        SettingsPage(
            title: "确认添加片源订阅",
            subtitle: pending.url,
            footnote: "通过 doki:// 链接打开时不会静默添加，请确认后再导入。"
        ) {
            SettingsPanel {
                SettingsGroup(title: "预览结果") {
                    if loading {
                        SettingsRowChrome {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text("正在解析订阅内容…").foregroundStyle(.secondary)
                            }
                        }
                    } else if let error {
                        SettingsNote(error, isWarning: true)
                    } else if let preview {
                        SettingsValueRow(title: "订阅名称", value: preview.suggestedName)
                        SettingsValueRow(title: "电视可用在线源", value: "\(preview.platformSupportedCount) 条")
                        if let skipped = preview.report.skippedSummary {
                            SettingsNote(skipped)
                        }
                        SettingsActionRow(title: preview.alreadySubscribed ? "确认更新订阅" : "确认添加") {
                            let sub = model.commitSourceSubscription(preview, customName: pending.suggestedName)
                            model.showToast("已添加订阅：\(sub.name)")
                            dismiss()
                        }
                    }
                    SettingsActionRow(title: "取消") {
                        dismiss()
                    }
                }
            }
        }
        .task {
            do {
                preview = try await model.previewSourceSubscription(pending.url, preferredName: pending.suggestedName)
                loading = false
            } catch {
                self.error = (error as? any LocalizedError)?.errorDescription ?? error.localizedDescription
                loading = false
            }
        }
    }
}
