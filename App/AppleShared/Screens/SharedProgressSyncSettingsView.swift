import SwiftUI
import DokiCore
import DokiAppCore

/// Unified Sync Center for iPhone & Mac:
/// coordinates Bangumi tracking policy + SyncServer cross-device sync behind one mental model.
struct SharedProgressSyncSettingsView: View {
    @Bindable var model: AppModel
    var showsNavigationTitle: Bool = true
    @State private var enabled = false
    @State private var primary = ""
    @State private var fallback = ""
    @State private var token = ""
    @State private var confirmClearToken = false
    @State private var confirmHistoryImport = false
    @State private var confirmBangumiResync = false
    @State private var confirmDiscardFailed = false
    @State private var confirmEnableAIAPIKeySync = false
    @State private var confirmClearRemoteAIAPIKeys = false
    @State private var pendingQueueExpanded = false
    @State private var statusMessage: String?
    @State private var statusIsError = false

    private var normalizedPrimary: String {
        ProgressSyncConfiguration.normalizeURLString(primary)
    }

    private var normalizedFallback: String {
        ProgressSyncConfiguration.normalizeURLString(fallback)
    }

    private var hasUnsavedChanges: Bool {
        enabled != model.progressSyncConfig.isEnabled
            || normalizedPrimary != model.progressSyncConfig.serverURL
            || normalizedFallback != model.progressSyncConfig.fallbackServerURL
            || !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isSyncBusy: Bool {
        model.isSyncingAll || model.progressSyncInFlight || model.preferenceSyncInFlight || model.syncBusy
    }

    private var accountLabel: String {
        guard let userKey = model.progressSyncUserKey else { return "未登录 Bangumi" }
        return "\(model.historyAccountTitle)（\(userKey)）"
    }

    var body: some View {
        Form {
            // MARK: - Unified Overview
            Section {
                LabeledContent("同步账号", value: accountLabel)
                LabeledContent("Bangumi 追番", value: model.syncStatus)
                if let accountError = model.accountError {
                    Label("Bangumi 拉取失败：\(accountError)", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("sync-bangumi-account-error")
                }
                let pendingItems = model.bangumiPendingIntentDisplays
                if !pendingItems.isEmpty {
                    SettingsAdvancedDisclosure(
                        title: "待同步队列",
                        badge: "\(pendingItems.count) 项",
                        isExpanded: $pendingQueueExpanded,
                        accessibilityID: "sync-pending-queue"
                    ) {
                        ForEach(pendingItems) { item in
                            HStack(alignment: .center, spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.subheadline)
                                    Text(item.detail)
                                        .font(.caption)
                                        .foregroundStyle(item.isBlocked ? .orange : .secondary)
                                }
                                Spacer()
                                Button("移除", role: .destructive) {
                                    model.discardSyncIntent(id: item.id)
                                }
                                #if os(macOS)
                                .controlSize(.small)
                                #endif
                            }
                        }
                    }
                }
                LabeledContent("跨端进度", value: model.progressSyncStatusSummary)
                LabeledContent("跨端偏好", value: model.preferenceSyncStatusSummary)

                #if os(macOS)
                HStack {
                    Spacer()
                    Button {
                        Task { await model.syncAll(trigger: .manual) }
                    } label: {
                        HStack(spacing: 6) {
                            if isSyncBusy {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text(isSyncBusy ? "正在同步全部…" : "立即同步全部")
                        }
                    }
                    .disabled(isSyncBusy || !model.isBangumiSignedIn || hasUnsavedChanges)
                    .accessibilityIdentifier("sync-all-now")
                }
                #else
                Button {
                    Task { await model.syncAll(trigger: .manual) }
                } label: {
                    HStack(spacing: 8) {
                        if isSyncBusy {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(isSyncBusy ? "正在同步全部…" : "立即同步全部")
                            .font(.body.weight(.semibold))
                    }
                }
                .disabled(isSyncBusy || !model.isBangumiSignedIn || hasUnsavedChanges)
                .accessibilityIdentifier("sync-all-now")
                #endif

                if model.progressSyncCheckWarning, let message = model.progressSyncCheckMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("同步总览")
            } footer: {
                Text("「立即同步全部」同时完成 Bangumi 收藏/分集已看与 SyncServer 进度/偏好的双向同步。")
            }

            // MARK: - Bangumi Tracking Policy (Animeko-inspired)
            Section {
                Toggle("未收藏观看自动加入「在看」", isOn: $model.bangumiSyncPolicy.autoCollectOnWatch)
                Toggle("「想看 / 搁置」观看时自动转为「在看」", isOn: $model.bangumiSyncPolicy.autoAdvanceToWatching)
                Toggle("看完全部正片自动标记「看过」", isOn: $model.bangumiSyncPolicy.autoCompleteWhenAllWatched)

                Picker("自动标已看阈值", selection: $model.bangumiSyncPolicy.watchThresholdPercent) {
                    Text("90%（默认）").tag(90)
                    Text("80%").tag(80)
                    Text("关闭自动标记").tag(0)
                }

                #if os(macOS)
                HStack(spacing: 10) {
                    if model.bangumiFailedSyncCount > 0 {
                        Button("清理 \(model.bangumiFailedSyncCount) 条被拒绝队列项", role: .destructive) {
                            confirmDiscardFailed = true
                        }
                    }
                    Spacer()
                    Button("从 Bangumi 重新拉取全部数据") {
                        confirmBangumiResync = true
                    }
                    .disabled(isSyncBusy || !model.isBangumiSignedIn)
                    .accessibilityIdentifier("sync-bangumi-resync-all")
                }
                #else
                Button("从 Bangumi 重新拉取全部数据") {
                    confirmBangumiResync = true
                }
                .disabled(isSyncBusy || !model.isBangumiSignedIn)
                .accessibilityIdentifier("sync-bangumi-resync-all")

                if model.bangumiFailedSyncCount > 0 {
                    Button("清理 \(model.bangumiFailedSyncCount) 条被拒绝的 Bangumi 队列项", role: .destructive) {
                        confirmDiscardFailed = true
                    }
                }
                #endif
            } header: {
                Text("Bangumi 追番策略")
            } footer: {
                Text("观看未收藏或「想看」作品时先自动加入「在看」，再写回分集已看，避免 Bangumi 接口拒绝。")
            }

            // MARK: - Cross-Device Sync Categories
            Section {
                Toggle("播放进度、历史与继续观看", isOn: $model.syncCategories.syncProgress)
                Toggle("片源配置、排序与选源记忆", isOn: $model.syncCategories.syncSources)
                Toggle("弹幕匹配、偏移与屏蔽规则", isOn: $model.syncCategories.syncDanmaku)
                Toggle("播放习惯、音轨字幕与追番策略", isOn: $model.syncCategories.syncBehavior)
                Toggle("搜索历史", isOn: $model.syncCategories.syncSearchHistory)
                Toggle("看板娘人设、记忆、AI 偏好与译文缓存", isOn: $model.syncCategories.syncAIConfig)
                    .accessibilityIdentifier("sync-cat-ai-config")
                Toggle("看板娘对话记录（不含原图）", isOn: $model.syncCategories.syncAIChatHistory)
                    .accessibilityIdentifier("sync-cat-ai-chat")
                Toggle("同步 AI API Key（默认关闭）", isOn: Binding(
                    get: { model.syncCategories.syncAIAPIKeys },
                    set: { newValue in
                        if newValue {
                            confirmEnableAIAPIKeySync = true
                        } else {
                            model.syncCategories.syncAIAPIKeys = false
                        }
                    }
                ))
                .accessibilityIdentifier("sync-cat-ai-api-keys")

                if model.syncCategories.syncAIAPIKeys {
                    let risk = model.aiAPIKeySyncRiskAssessment
                    Label(
                        risk.summary,
                        systemImage: risk.isElevated ? "exclamationmark.triangle.fill" : "key.fill"
                    )
                    .font(.footnote)
                    .foregroundStyle(risk.isElevated ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sync-ai-api-keys-risk-note")
                }

                if model.progressSyncConfig.isEnabled && model.progressSyncConfig.isConfigured && model.progressSyncUserKey != nil && (model.syncCategories.syncAIAPIKeys || model.hasRemoteAIAPIKeysAvailable) {
                    Button("清除同步服务器上的 AI API Key", role: .destructive) {
                        confirmClearRemoteAIAPIKeys = true
                    }
                    .disabled(isSyncBusy)
                    .accessibilityIdentifier("sync-clear-remote-ai-keys")
                }
            } header: {
                Text("跨端同步内容")
            } footer: {
                Text("外观主题、弹幕视觉排版（字号/透明度/区域/密度）、网络线路、离线包与缓存始终保留在本机；API Key 默认仅存本机钥匙串，仅在手动开启后同步至你的自建服务器。")
            }

            // MARK: - SyncServer Configuration
            Section {
                Toggle("启用跨端进度与资源同步", isOn: $enabled)
                LabeledContent("主服务器") {
                    TextField("", text: $primary, prompt: Text("https://sync.example.com"))
                        .labelsHidden()
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #else
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: 320)
                        #endif
                }
                LabeledContent("备用服务器") {
                    TextField("", text: $fallback, prompt: Text("可选"))
                        .labelsHidden()
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #else
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: 320)
                        #endif
                }
                LabeledContent("访问口令") {
                    SecureField(
                        "",
                        text: $token,
                        prompt: Text(model.hasSavedProgressSyncToken ? "已保存，留空保留" : "可选")
                    )
                    .labelsHidden()
                    #if os(iOS)
                    .multilineTextAlignment(.trailing)
                    #else
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: 320)
                    #endif
                }
                if model.hasSavedProgressSyncToken {
                    Button("清除已保存口令", role: .destructive) {
                        confirmClearToken = true
                    }
                }
            } header: {
                Text("SyncServer 服务器")
            } footer: {
                Text("支持 http:// 局域网地址或 https:// 云端地址；更换地址或停用同步不会删除本机观看记录与偏好。")
            }

            // MARK: - Server Actions
            Section {
                if let builtIn = model.builtInProgressSyncServerURL,
                   normalizedPrimary != builtIn {
                    Button("使用内置同步服务器") {
                        enabled = true
                        primary = builtIn
                        fallback = ""
                        statusMessage = "已填入内置服务器，点“保存”生效"
                        statusIsError = false
                    }
                }

                #if os(macOS)
                HStack(spacing: 10) {
                    if model.canImportDeviceHistoryForHomeSync {
                        Button("导入本机游客观看记录") {
                            confirmHistoryImport = true
                        }
                    }
                    Spacer()
                    Button {
                        Task {
                            await model.checkProgressSyncConnection(
                                draftPrimary: primary,
                                draftFallback: fallback,
                                draftToken: token
                            )
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if model.progressSyncChecking {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text(model.progressSyncChecking ? "检查中…" : "测试连接")
                        }
                    }
                    .disabled(model.progressSyncChecking || (normalizedPrimary.isEmpty && normalizedFallback.isEmpty))

                    Button("保存服务器配置") {
                        saveConfiguration()
                    }
                    .disabled(!hasUnsavedChanges)
                }
                #else
                Button {
                    saveConfiguration()
                } label: {
                    Text("保存服务器配置")
                        .font(.body.weight(.semibold))
                }

                Button {
                    Task {
                        await model.checkProgressSyncConnection(
                            draftPrimary: primary,
                            draftFallback: fallback,
                            draftToken: token
                        )
                    }
                } label: {
                    HStack(spacing: 8) {
                        if model.progressSyncChecking {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(model.progressSyncChecking ? "检查中…" : "测试连接")
                    }
                }
                .disabled(model.progressSyncChecking || (normalizedPrimary.isEmpty && normalizedFallback.isEmpty))

                if model.canImportDeviceHistoryForHomeSync {
                    Button("导入本机游客观看记录") {
                        confirmHistoryImport = true
                    }
                }
                #endif

                if model.progressSyncChecking {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在测试服务器连接…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else if let message = model.progressSyncCheckMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(model.progressSyncCheckWarning ? .red : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(statusIsError ? .red : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("服务器操作")
            } footer: {
                Text(
                    hasUnsavedChanges
                        ? "有未保存的服务器修改：可直接点「测试连接」验证当前输入，确认后点「保存服务器配置」生效，再执行「立即同步全部」。"
                        : "单次 /v2/sync 请求同时完成进度与偏好同步；兼容旧版 v1–v3 服务端。"
                )
            }
        }
        .formStyle(.grouped)
        .modifier(OptionalNavigationTitle(title: showsNavigationTitle ? "同步中心" : nil))
        .accessibilityIdentifier("progress-sync-root")
        .confirmationDialog(
            "清除已保存的同步口令？",
            isPresented: $confirmClearToken,
            titleVisibility: .visible
        ) {
            Button("清除口令", role: .destructive) {
                clearSavedToken()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清除后服务器将无法鉴权，直到你重新填写口令。")
        }
        .confirmationDialog(
            "同步本机观看记录？",
            isPresented: $confirmHistoryImport,
            titleVisibility: .visible
        ) {
            Button("导入到当前账号") {
                model.importDeviceHistoryForHomeSync()
                statusMessage = "已将本机观看记录加入同步"
                statusIsError = false
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("本机游客模式留下的续播位置会合并进当前账号的共享历史。")
        }
        .confirmationDialog(
            "从 Bangumi 重新拉取全部数据？",
            isPresented: $confirmBangumiResync,
            titleVisibility: .visible
        ) {
            Button("重新拉取") {
                Task { await model.resyncAllBangumiData() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会先提交本机待同步队列，再全量拉取 Bangumi 收藏及所有「在看」作品的分集已看状态。")
        }
        .confirmationDialog(
            "清理被拒绝的 Bangumi 队列项？",
            isPresented: $confirmDiscardFailed,
            titleVisibility: .visible
        ) {
            Button("清理失败项", role: .destructive) {
                model.discardAllFailedSyncIntents()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅移除已被 Bangumi 返回 4xx 拒绝的挂起项，不影响其他已同步数据。")
        }
        .alert(
            "开启 AI API Key 服务器同步？",
            isPresented: $confirmEnableAIAPIKeySync
        ) {
            Button("确认开启") {
                model.syncCategories.syncAIAPIKeys = true
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(model.aiAPIKeySyncRiskAssessment.summary)
        }
        .confirmationDialog(
            "清除同步服务器上的 AI API Key？",
            isPresented: $confirmClearRemoteAIAPIKeys,
            titleVisibility: .visible
        ) {
            Button("清除云端密钥", role: .destructive) {
                Task { await model.clearRemoteAIAPIKeys() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会关闭本机密钥同步并擦除同步服务器数据库中已保存的 AI API Key 记录，不会删除本机系统钥匙串中的密钥。")
        }
        .onAppear {
            reloadDraft()
        }
        .onChange(of: model.progressSyncConfig) { _, _ in
            reloadDraft()
        }
    }

    private func reloadDraft() {
        enabled = model.progressSyncConfig.isEnabled
        primary = model.progressSyncConfig.serverURL
        fallback = model.progressSyncConfig.fallbackServerURL
        token = ""
    }

    private func saveConfiguration() {
        statusMessage = nil
        statusIsError = false
        do {
            try model.saveProgressSyncConfiguration(
                enabled: enabled,
                serverURL: primary,
                fallbackServerURL: fallback,
                tokenInput: token
            )
            token = ""
            reloadDraft()
            statusMessage = "已保存同步配置"
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func clearSavedToken() {
        statusMessage = nil
        statusIsError = false
        do {
            try model.saveProgressSyncConfiguration(
                enabled: enabled,
                serverURL: primary,
                fallbackServerURL: fallback,
                tokenInput: nil,
                clearToken: true
            )
            token = ""
            reloadDraft()
            statusMessage = "已清除同步口令"
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }
}
