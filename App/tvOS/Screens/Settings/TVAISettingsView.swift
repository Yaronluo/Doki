#if os(tvOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

/// Living-room 10-foot AI assistant settings view using DokiTV's custom grouped
/// `SettingsPage`/`SettingsPanel` layout (avoiding tvOS `.sheet + Form` quirks).
struct TVAISettingsView: View {
    @Bindable var model: AppModel
    @State private var apiKeyDraft = ""
    @State private var baseURLDraft = ""
    @State private var customModelDraft = ""
    @State private var keyFeedback: String?
    @State private var showClearKeyConfirm = false
    @State private var showClearTranslationsConfirm = false
    @State private var showImportRemoteKeysConfirm = false

    private var ai: AICompanionModel { model.ai }
    private var activeProfile: AIProviderProfile { ai.activeProfile }
    private var tvProviders: [AIProviderKind] {
        AIProviderKind.allCases.filter { $0 != .appleFoundation }
    }

    private var hasSavedKey: Bool {
        ai.apiKey(for: activeProfile) != nil
    }

    var body: some View {
        SettingsPage(
            title: "AI 助手",
            subtitle: "配置模型以开启电视端日文资料翻译、AI 联想搜索、播放器陪看微吐槽与一键导览",
            footnote: ai.isActiveProviderReady
                ? "当前已就绪：\(activeProfile.providerKind.displayName) · \(activeProfile.currentModelDescriptor.displayName)"
                : "提示：可打开「手机助手」扫码，直接从手机粘贴 API Key 一键推送到电视。"
        ) {
            SettingsPanel {
                SettingsGroup(
                    title: "模型与连接",
                    footer: "tvOS 不支持 Apple 端侧模型，请使用云端 API 或局域网 Ollama。密钥默认仅保存在本机钥匙串，可在同步中心按需开启自建服务器同步。"
                ) {
                    if model.hasRemoteAIAPIKeysAvailable
                        && !model.syncCategories.syncAIAPIKeys
                        && model.progressSyncConfig.isEnabled
                        && model.progressSyncConfig.isConfigured {
                        SettingsActionRow(
                            title: "从同步服务器导入 API Key",
                            detail: "检测到云端已有密钥，点击开启密钥同步并导入到电视钥匙串",
                            symbol: "icloud.and.arrow.down",
                            identifier: "tv-ai-import-remote-keys"
                        ) {
                            showImportRemoteKeysConfirm = true
                        }
                    }

                    SettingsChoiceLink(
                        title: "模型供应商",
                        valueText: activeProfile.providerKind.displayName,
                        options: tvProviders.map {
                            SettingsChoice(title: $0.displayName, detail: $0.subtitle, value: $0)
                        },
                        selection: Binding(
                            get: { activeProfile.providerKind == .appleFoundation ? .deepseek : activeProfile.providerKind },
                            set: { newKind in
                                ai.selectProvider(newKind)
                                syncDrafts()
                            }
                        ),
                        footer: "推荐使用 DeepSeek、OpenAI、Gemini、Claude 或局域网 Ollama。"
                    )

                    SettingsChoiceLink(
                        title: "当前模型",
                        valueText: activeProfile.currentModelDescriptor.displayName,
                        options: activeProfile.effectiveModels.map {
                            SettingsChoice(title: $0.displayName, detail: $0.id == $0.displayName ? nil : $0.id, value: $0.id)
                        },
                        selection: Binding(
                            get: { activeProfile.modelID },
                            set: { newID in
                                ai.updateActiveProfile { $0.modelID = newID }
                                customModelDraft = newID
                            }
                        )
                    )

                    if activeProfile.providerKind.supportsModelDiscovery {
                        SettingsActionRow(
                            title: ai.isRefreshingModels ? "正在刷新模型列表…" : "刷新可用模型列表",
                            detail: "当前已收录 \(activeProfile.effectiveModels.count) 个模型",
                            symbol: "arrow.clockwise",
                            identifier: "tv-ai-refresh-models",
                            enabled: !ai.isRefreshingModels
                        ) {
                            Task { await ai.refreshModelsForActiveProfile() }
                        }
                    }

                    SettingsDestinationRow(
                        title: "手机扫码推送 API Key（推荐）",
                        value: model.webRemoteServerRunning ? "助手运行中" : "打开扫码",
                        detail: "用手机浏览器直接粘贴 API Key、接口地址和模型 ID，免遥控器输入",
                        identifier: "tv-ai-open-web-remote"
                    ) {
                        LANWebRemoteSettingsView(model: model)
                    }

                    if activeProfile.providerKind.requiresAPIKey {
                        SettingsSecureField(
                            title: "API Key",
                            placeholder: hasSavedKey ? "已保存，输入可覆盖" : "输入或通过手机助手推送",
                            text: $apiKeyDraft,
                            identifier: "tv-ai-api-key-field"
                        )

                        if !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            SettingsActionRow(
                                title: "保存 API Key 到本机钥匙串",
                                symbol: "key.fill",
                                identifier: "tv-ai-save-key"
                            ) {
                                commitAPIKey()
                            }
                        }
                    }

                    SettingsActionRow(
                        title: ai.isTestingConnection ? "正在测试连接…" : "测试模型连接",
                        detail: connectionBadgeText,
                        symbol: "bolt.horizontal.circle",
                        identifier: "tv-ai-test-connection",
                        enabled: !ai.isTestingConnection
                    ) {
                        if !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            commitAPIKey()
                        }
                        Task { await ai.testActiveConnection() }
                    }

                    if let discoveryError = ai.modelDiscoveryError, !discoveryError.isEmpty {
                        SettingsNote(discoveryError, isWarning: true, identifier: "tv-ai-discovery-error")
                    }

                    if let result = ai.connectionResult {
                        SettingsNote(result.detail, isWarning: !result.ok, identifier: "tv-ai-connection-note")
                    } else if let keyFeedback {
                        SettingsNote(keyFeedback)
                    }
                }

                SettingsGroup(
                    title: "客厅 AI 功能",
                    footer: "开启自动翻译后，详情页日文简介、分集标题、声优与厂牌资料会自动译为简体中文并永久缓存在本机。"
                ) {
                    SettingsToggleRow(
                        title: "AI 聚合搜索",
                        isOn: Binding(
                            get: { ai.aiSearchEnabled },
                            set: { ai.aiSearchEnabled = $0 }
                        ),
                        identifier: "tv-ai-search-toggle"
                    )

                    SettingsToggleRow(
                        title: "自动翻译日文资料",
                        isOn: Binding(
                            get: { ai.autoTranslateForeignMetadata },
                            set: { ai.autoTranslateForeignMetadata = $0 }
                        ),
                        identifier: "tv-ai-translate-toggle"
                    )

                    SettingsToggleRow(
                        title: "播放器陪看微吐槽",
                        isOn: Binding(
                            get: { ai.watchAlongBubblesEnabled },
                            set: { ai.watchAlongBubblesEnabled = $0 }
                        ),
                        identifier: "tv-ai-watchalong-toggle"
                    )

                    if ai.personas.count > 1 {
                        SettingsChoiceLink(
                            title: "看板娘语气",
                            valueText: ai.activePersona.name,
                            options: ai.personas.map {
                                SettingsChoice(title: $0.name, detail: $0.workTitle, value: $0.id)
                            },
                            selection: Binding(
                                get: { ai.activePersonaID },
                                set: { ai.selectPersona($0) }
                            )
                        )
                    }
                }

                SettingsGroup(
                    title: "多槽位路由与用量统计",
                    footer: "轻量快模型用于翻译、AI 搜番与微吐槽（自动关闭深度思考）；主模型遇限流或 5xx 时自动切一次备用模型。"
                ) {
                    let readyProfiles = ai.profiles.filter { $0.providerKind != .appleFoundation && ai.isProfileReady($0) }
                    SettingsChoiceLink(
                        title: "轻量快模型",
                        valueText: ai.lightweightProfileID.flatMap { id in
                            ai.profiles.first(where: { $0.id == id }).map { "\($0.providerKind.displayName) · \($0.modelID)" }
                        } ?? "跟随主模型",
                        options: [SettingsChoice(title: "跟随主模型（自动关思考）", detail: nil, value: "")] + readyProfiles.map {
                            SettingsChoice(title: "\($0.providerKind.displayName) · \($0.modelID)", detail: nil, value: $0.id)
                        },
                        selection: Binding(
                            get: { ai.lightweightProfileID ?? "" },
                            set: { ai.setTaskRoutingSlot(.lightweight, profileID: $0.isEmpty ? nil : $0, modelID: nil) }
                        )
                    )

                    SettingsChoiceLink(
                        title: "故障备用模型",
                        valueText: ai.fallbackProfileID.flatMap { id in
                            ai.profiles.first(where: { $0.id == id }).map { "\($0.providerKind.displayName) · \($0.modelID)" }
                        } ?? "不启用",
                        options: [SettingsChoice(title: "不启用", detail: nil, value: "")] + readyProfiles.map {
                            SettingsChoice(title: "\($0.providerKind.displayName) · \($0.modelID)", detail: nil, value: $0.id)
                        },
                        selection: Binding(
                            get: { ai.fallbackProfileID ?? "" },
                            set: { ai.setTaskRoutingSlot(.fallback, profileID: $0.isEmpty ? nil : $0, modelID: nil) }
                        )
                    )

                    SettingsActionRow(
                        title: "累计用量：\(ai.usageLedger.totalRequests) 次 · \(ai.usageLedger.totalTokens) tokens",
                        detail: ai.usageLedger.totalRequests > 0 ? "点击清零统计" : "尚无本机调用记录",
                        symbol: "chart.bar",
                        identifier: "tv-ai-usage-reset",
                        enabled: ai.usageLedger.totalRequests > 0
                    ) {
                        ai.resetUsageLedger()
                    }
                }

                SettingsGroup(title: "隐私与自定义接口") {
                    SettingsToggleRow(
                        title: "允许读取追番台账",
                        isOn: Binding(
                            get: { ai.allowLibraryContext },
                            set: { ai.allowLibraryContext = $0 }
                        ),
                        identifier: "tv-ai-privacy-library"
                    )

                    SettingsToggleRow(
                        title: "允许读取观看进度",
                        isOn: Binding(
                            get: { ai.allowProgressContext },
                            set: { ai.allowProgressContext = $0 }
                        ),
                        identifier: "tv-ai-privacy-progress"
                    )

                    SettingsField(
                        title: "接口地址",
                        placeholder: activeProfile.providerKind.defaultBaseURL,
                        text: $baseURLDraft,
                        identifier: "tv-ai-base-url-field",
                        autocapitalization: .none,
                        disableAutocorrection: true
                    )
                    .onChange(of: baseURLDraft) { _, newValue in
                        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        let resolved = (trimmed.isEmpty && activeProfile.providerKind != .customOpenAI)
                            ? activeProfile.providerKind.defaultBaseURL
                            : trimmed
                        if resolved != activeProfile.baseURL {
                            ai.updateActiveProfile { $0.baseURL = resolved }
                        }
                    }

                    SettingsField(
                        title: "自定义模型 ID",
                        placeholder: activeProfile.modelID,
                        text: $customModelDraft,
                        identifier: "tv-ai-model-id-field",
                        autocapitalization: .none,
                        disableAutocorrection: true
                    )
                    .onChange(of: customModelDraft) { _, newValue in
                        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty && trimmed != activeProfile.modelID {
                            ai.updateActiveProfile { $0.modelID = trimmed }
                        }
                    }
                }

                SettingsGroup(title: "缓存与重置") {
                    let stats = ai.translationCacheStats()
                    SettingsActionRow(
                        title: "清空 AI 联想搜索缓存",
                        detail: ai.aiSearchCacheCount == 0 ? "暂无缓存" : "已缓存 \(ai.aiSearchCacheCount) 条",
                        symbol: "trash",
                        identifier: "tv-ai-clear-search-cache",
                        enabled: ai.aiSearchCacheCount > 0
                    ) {
                        ai.clearAISearchCache()
                    }

                    SettingsActionRow(
                        title: "清空日文资料译文缓存",
                        detail: stats.count == 0 ? "暂无译文缓存" : "\(stats.count) 条 · \(stats.formattedSize)",
                        symbol: "trash",
                        destructive: true,
                        identifier: "tv-ai-clear-translation-cache",
                        enabled: stats.count > 0
                    ) {
                        showClearTranslationsConfirm = true
                    }

                    if hasSavedKey {
                        SettingsActionRow(
                            title: "移除 \(activeProfile.providerKind.displayName) API Key",
                            symbol: "key.slash",
                            destructive: true,
                            identifier: "tv-ai-clear-key"
                        ) {
                            showClearKeyConfirm = true
                        }
                    }
                }
            }
        }
        .dokiSubmenuEscapePop(isActive: true)
        .onAppear {
            if ai.activeProfile.providerKind == .appleFoundation {
                ai.selectProvider(.deepseek)
            }
            syncDrafts()
        }
        .confirmationDialog("移除 \(activeProfile.providerKind.displayName) API Key？", isPresented: $showClearKeyConfirm) {
            Button("移除密钥", role: .destructive) {
                ai.clearAPIKey(for: activeProfile)
                apiKeyDraft = ""
                keyFeedback = "已从钥匙串移除。"
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("清空全部译文缓存？", isPresented: $showClearTranslationsConfirm) {
            Button("清空译文缓存", role: .destructive) {
                ai.clearAllTranslationsCache()
            }
            Button("取消", role: .cancel) {}
        }
        .alert("将 API Key 同步到你的服务器？", isPresented: $model.pendingAIAPIKeySyncPrompt) {
            Button("开启服务器同步") {
                model.enableAIAPIKeySyncFromPrompt()
            }
            Button("仅存本机", role: .cancel) {
                model.dismissAIAPIKeySyncPrompt()
            }
        } message: {
            Text("检测到你已配置同步服务器。开启后将在你的多台设备间同步 AI API Key。\n\n\(model.aiAPIKeySyncRiskAssessment.summary)")
        }
        .alert("开启密钥同步并导入 API Key？", isPresented: $showImportRemoteKeysConfirm) {
            Button("开启并导入") {
                model.enableAIAPIKeySyncAndImport()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将从你的同步服务器导入已保存的 AI API Key 到本机钥匙串。\n\n\(model.aiAPIKeySyncRiskAssessment.summary)")
        }
        .accessibilityIdentifier("tv-settings-ai-root")
    }

    private var connectionBadgeText: String {
        if ai.isTestingConnection { return "测试中" }
        guard let result = ai.connectionResult else {
            return hasSavedKey || !activeProfile.providerKind.requiresAPIKey ? "点击测速与校验密钥" : "尚未配置 API Key"
        }
        return result.ok ? "可用 · \(result.latencyMs) ms" : "连接失败"
    }

    private func syncDrafts() {
        apiKeyDraft = ""
        baseURLDraft = activeProfile.baseURL
        customModelDraft = activeProfile.modelID
        keyFeedback = nil
    }

    private func commitAPIKey() {
        if let err = ai.saveAPIKey(apiKeyDraft, for: activeProfile) {
            keyFeedback = "保存失败：\(err)"
        } else {
            apiKeyDraft = ""
            keyFeedback = "已保存至电视钥匙串。"
        }
    }
}
#endif
