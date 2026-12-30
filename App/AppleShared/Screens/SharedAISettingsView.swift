import SwiftUI
import DokiCore
import DokiAI
import DokiAppCore
import DokiUI

struct SharedAISettingsView: View {
    @Bindable var model: AppModel
    var showsNavigationTitle: Bool = true
    @State private var apiKeyDraft = ""
    @State private var baseURLDraft = ""
    @State private var customModelDraft = ""
    @State private var tavilyKeyDraft = ""
    @State private var searxngURLDraft = ""
    @State private var keySaveFeedback: String?
    @State private var tavilySaveFeedback: String?
    @State private var showAdvanced = false
    @State private var showClearKeyConfirm = false
    @State private var showClearHistoryConfirm = false
    @State private var showClearTranslationsConfirm = false
    @State private var showImportRemoteKeysConfirm = false
    #if os(macOS)
    @State private var showMemoriesSheet = false
    #endif

    private var ai: AICompanionModel { model.ai }
    private var activeProfile: AIProviderProfile { ai.activeProfile }

    private var hasSavedKey: Bool {
        ai.apiKey(for: activeProfile) != nil
    }

    private var isDraftDirty: Bool {
        !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Form {
            modelSection
            taskRoutingSection
            credentialsSection
            webSearchSection
            privacySection
            companionSection
            #if os(iOS) || os(macOS)
            aiSearchSection
            #endif
            translationSection
            usageLedgerSection
            advancedSection
            resetSection
        }
        .formStyle(.grouped)
        .aiSettingsPageChrome()
        .modifier(SharedAISettingsTitleModifier(title: "看板娘", enabled: showsNavigationTitle))
        .accessibilityIdentifier("settings-ai-root")
        #if os(macOS)
        .sheet(isPresented: $showMemoriesSheet) {
            VStack(spacing: 0) {
                HStack {
                    Text("本地羁绊记忆")
                        .font(.headline)
                    Spacer()
                    Button("完成") { showMemoriesSheet = false }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                Divider()
                SharedAIMemoriesManagerView(ai: ai, showsNavigationTitle: false)
            }
            .frame(minWidth: 460, idealWidth: 500, minHeight: 420, idealHeight: 500)
        }
        #endif
        .onAppear {
            syncDraftsFromActiveProfile()
        }
        .onChange(of: ai.activeProfileID) { _, _ in
            syncDraftsFromActiveProfile()
        }
        .confirmationDialog(
            "移除 \(activeProfile.providerKind.displayName) 的 API Key？",
            isPresented: $showClearKeyConfirm,
            titleVisibility: .visible
        ) {
            Button("移除密钥", role: .destructive) {
                ai.clearAPIKey(for: activeProfile)
                apiKeyDraft = ""
                keySaveFeedback = "已从系统钥匙串移除。"
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog(
            "清空全部 AI 对话记录？",
            isPresented: $showClearHistoryConfirm,
            titleVisibility: .visible
        ) {
            Button("清空全部对话", role: .destructive) {
                ai.clearAllConversations()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅清除当前账号在本机保存的聊天记录，不会删除已保存的 API Key 与模型配置。")
        }
        .confirmationDialog(
            "清空全部 AI 译文缓存？",
            isPresented: $showClearTranslationsConfirm,
            titleVisibility: .visible
        ) {
            Button("清空译文缓存", role: .destructive) {
                ai.clearAllTranslationsCache()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清除后再次翻译同一部番剧、角色或厂牌的日文资料时将重新请求模型。")
        }
        .alert(
            "将 API Key 同步到你的服务器？",
            isPresented: $model.pendingAIAPIKeySyncPrompt
        ) {
            Button("开启服务器同步") {
                model.enableAIAPIKeySyncFromPrompt()
            }
            Button("仅存本机", role: .cancel) {
                model.dismissAIAPIKeySyncPrompt()
            }
        } message: {
            Text("检测到你已配置同步服务器。开启后将在你的多台设备间同步 AI API Key。\n\n\(model.aiAPIKeySyncRiskAssessment.summary)")
        }
        .alert(
            "开启密钥同步并导入 API Key？",
            isPresented: $showImportRemoteKeysConfirm
        ) {
            Button("开启并导入") {
                model.enableAIAPIKeySyncAndImport()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将从你的同步服务器导入已保存的 AI API Key 到本机系统钥匙串。\n\n\(model.aiAPIKeySyncRiskAssessment.summary)")
        }
    }

    // MARK: - 1. Model

    private var modelSection: some View {
        let descriptor = activeProfile.currentModelDescriptor
        let models = activeProfile.effectiveModels
        return Section {
            Picker("模型供应商", selection: Binding(
                get: { activeProfile.providerKind },
                set: { newKind in
                    ai.selectProvider(newKind)
                }
            )) {
                ForEach(AIProviderKind.allCases) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }
            #if os(iOS)
            .pickerStyle(.navigationLink)
            #endif
            .accessibilityIdentifier("ai-provider-picker")
            .aiSettingsRowCard()

            Picker("当前模型", selection: Binding(
                get: { activeProfile.modelID },
                set: { newID in
                    ai.updateActiveProfile { $0.modelID = newID }
                    customModelDraft = newID
                }
            )) {
                ForEach(models) { item in
                    Text(item.displayName).tag(item.id)
                }
            }
            #if os(iOS)
            .pickerStyle(.navigationLink)
            #endif
            .accessibilityIdentifier("ai-model-picker")
            .aiSettingsRowCard()

            if activeProfile.providerKind.supportsModelDiscovery {
                #if os(macOS)
                LabeledContent("可用模型") {
                    HStack(spacing: 8) {
                        Text("\(models.count) 个")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Button {
                            if isDraftDirty, !commitAPIKey() {
                                return
                            }
                            Task { await ai.refreshModelsForActiveProfile() }
                        } label: {
                            HStack(spacing: 5) {
                                if ai.isRefreshingModels {
                                    ProgressView().controlSize(.mini)
                                }
                                Text(ai.isRefreshingModels ? "刷新中…" : "刷新列表")
                            }
                        }
                        .controlSize(.small)
                        .disabled(ai.isRefreshingModels)
                        .accessibilityIdentifier("ai-refresh-models-button")
                    }
                }
                #else
                Button {
                    if isDraftDirty, !commitAPIKey() {
                        return
                    }
                    Task { await ai.refreshModelsForActiveProfile() }
                } label: {
                    HStack {
                        Text(ai.isRefreshingModels ? "正在刷新模型列表…" : "刷新模型列表")
                        Spacer()
                        if ai.isRefreshingModels {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(ai.isRefreshingModels)
                .accessibilityIdentifier("ai-refresh-models-button")
                .aiSettingsRowCard()
                #endif
            }

            if activeProfile.providerKind != .appleFoundation {
                Toggle("深度思考", isOn: Binding(
                    get: { activeProfile.thinkingEnabled },
                    set: { enabled in
                        ai.updateActiveProfile { $0.thinkingEnabled = enabled }
                    }
                ))
                .accessibilityIdentifier("ai-thinking-toggle")
                .aiSettingsRowCard()

                if activeProfile.thinkingEnabled &&
                    (activeProfile.providerKind == .openai || activeProfile.providerKind == .anthropic) {
                    Picker("思考强度", selection: Binding(
                        get: { activeProfile.thinkingEffort },
                        set: { effort in
                            ai.updateActiveProfile { $0.thinkingEffort = effort }
                        }
                    )) {
                        ForEach(AIThinkingEffort.allCases) { effort in
                            Text(effort.title).tag(effort)
                        }
                    }
                    .aiSettingsRowCard()
                }
            }
        } header: {
            Text("模型")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text(activeProfile.providerKind.subtitle)
                HStack(spacing: 6) {
                    capabilityPill("文本", supported: true)
                    capabilityPill("看图", supported: descriptor.supportsVision)
                    capabilityPill("思考", supported: descriptor.supportsThinking)
                    capabilityPill("联网", supported: descriptor.supportsNativeWebSearch)
                }
                if let discoveryError = ai.modelDiscoveryError {
                    Text(discoveryError)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    // MARK: - 2. Credentials & Connection Test

    private var credentialsSection: some View {
        Section {
            if model.hasRemoteAIAPIKeysAvailable
                && !model.syncCategories.syncAIAPIKeys
                && model.progressSyncConfig.isEnabled
                && model.progressSyncConfig.isConfigured {
                #if os(macOS)
                LabeledContent {
                    Button("开启并导入") {
                        showImportRemoteKeysConfirm = true
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("ai-import-remote-keys-button")
                } label: {
                    Label("同步服务器已有保存的 API Key", systemImage: "icloud.and.arrow.down")
                        .font(.subheadline)
                }
                #else
                Button {
                    showImportRemoteKeysConfirm = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "icloud.and.arrow.down")
                            .foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("同步服务器已有保存的 API Key")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Text("点此开启密钥同步并一键导入到本机钥匙串")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .accessibilityIdentifier("ai-import-remote-keys-button")
                .aiSettingsRowCard()
                #endif
            }

            if activeProfile.providerKind.requiresAPIKey {
                #if os(macOS)
                LabeledContent("API Key") {
                    HStack(spacing: 8) {
                        SecureField(
                            "API Key",
                            text: $apiKeyDraft,
                            prompt: Text(hasSavedKey ? "已保存，输入可更新" : "输入 \(activeProfile.providerKind.displayName) API Key")
                        )
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 280)
                        .autocorrectionDisabled()
                        .onSubmit {
                            if isDraftDirty { commitAPIKey() }
                        }
                        .accessibilityIdentifier("ai-api-key-field")

                        if isDraftDirty {
                            Button("保存") {
                                commitAPIKey()
                            }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("ai-save-key-button")
                        } else if hasSavedKey {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.subheadline)
                                .foregroundStyle(.green)
                                .accessibilityLabel("密钥已保存")
                        }
                    }
                }
                #else
                HStack(spacing: 10) {
                    Text("API Key")
                        .foregroundStyle(.primary)
                    SecureField(
                        hasSavedKey ? "已保存，输入可更新" : "输入 \(activeProfile.providerKind.displayName) API Key",
                        text: $apiKeyDraft
                    )
                    .multilineTextAlignment(.trailing)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit {
                        if isDraftDirty { commitAPIKey() }
                    }
                    .accessibilityIdentifier("ai-api-key-field")

                    if hasSavedKey && !isDraftDirty {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.subheadline)
                            .foregroundStyle(.green)
                            .accessibilityLabel("密钥已保存")
                    }
                }
                .aiSettingsRowCard()

                if isDraftDirty {
                    Button {
                        commitAPIKey()
                    } label: {
                        Label("保存到钥匙串", systemImage: "key.fill")
                    }
                    .accessibilityIdentifier("ai-save-key-button")
                    .aiSettingsRowCard()
                }
                #endif
            } else if activeProfile.providerKind == .appleFoundation {
                let status = AIProviderClient.appleFoundationAvailabilityDescription()
                Label(status.message, systemImage: status.available ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(status.available ? .green : .orange)
                    .aiSettingsRowCard()
            } else {
                #if os(macOS)
                LabeledContent("可选 API Key") {
                    HStack(spacing: 8) {
                        SecureField("可选 API Key", text: $apiKeyDraft, prompt: Text("本地模型通常留空"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 280)
                            .autocorrectionDisabled()
                            .onSubmit {
                                if isDraftDirty { commitAPIKey() }
                            }
                        if isDraftDirty {
                            Button("保存") {
                                commitAPIKey()
                            }
                            .controlSize(.small)
                        }
                    }
                }
                #else
                SecureField("可选 API Key（本地模型通常留空）", text: $apiKeyDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit {
                        if isDraftDirty { commitAPIKey() }
                    }
                    .aiSettingsRowCard()

                if isDraftDirty {
                    Button("保存可选密钥") {
                        commitAPIKey()
                    }
                    .aiSettingsRowCard()
                }
                #endif
            }

            #if os(macOS)
            LabeledContent("连接测试") {
                HStack(spacing: 10) {
                    if let result = ai.connectionResult {
                        HStack(spacing: 4) {
                            Image(systemName: result.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                            Text(result.ok ? "可用 · \(result.latencyMs) ms" : "连接失败")
                        }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(result.ok ? .green : .red)
                    }
                    Button {
                        if isDraftDirty, !commitAPIKey() {
                            return
                        }
                        Task { await ai.testActiveConnection() }
                    } label: {
                        HStack(spacing: 5) {
                            if ai.isTestingConnection {
                                ProgressView().controlSize(.mini)
                            }
                            Text(ai.isTestingConnection ? "测试中…" : "测试连接")
                        }
                    }
                    .controlSize(.small)
                    .disabled(ai.isTestingConnection)
                    .accessibilityIdentifier("ai-test-connection-button")
                }
            }
            #else
            Button {
                if isDraftDirty, !commitAPIKey() {
                    return
                }
                Task { await ai.testActiveConnection() }
            } label: {
                HStack {
                    Text(ai.isTestingConnection ? "正在测试连接…" : "测试连接")
                    Spacer()
                    if ai.isTestingConnection {
                        ProgressView().controlSize(.small)
                    } else if let result = ai.connectionResult {
                        HStack(spacing: 4) {
                            Image(systemName: result.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                            Text(result.ok ? "\(result.latencyMs) ms" : "失败")
                        }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(result.ok ? .green : .red)
                    }
                }
            }
            .disabled(ai.isTestingConnection)
            .accessibilityIdentifier("ai-test-connection-button")
            .aiSettingsRowCard()
            #endif
        } header: {
            Text("API 密钥与连接")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let result = ai.connectionResult {
                    Text(result.detail)
                        .foregroundStyle(result.ok ? Color.secondary : Color.red)
                        .accessibilityIdentifier("ai-test-connection-detail")
                } else if let keySaveFeedback {
                    Text(keySaveFeedback)
                }
                Text(
                    model.syncCategories.syncAIAPIKeys
                        ? "密钥保存在本机系统钥匙串，并已开启自建同步服务器同步；可随时在「同步中心」关闭或清除云端密钥。"
                        : "密钥默认仅保存在本机系统钥匙串，可在「同步中心」按需开启自建服务器同步。"
                )
            }
        }
    }

    // MARK: - 3. Web Search & Source Discovery

    private var webSearchSection: some View {
        let hasTavilyKey = ai.tavilyAPIKey() != nil
        let tavilyDirty = !tavilyKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return Section {
            Toggle("模型原生联网寻源", isOn: Binding(
                get: { ai.webSearchSettings.allowNativeWebSearch },
                set: { ai.webSearchSettings.allowNativeWebSearch = $0 }
            ))
            .accessibilityIdentifier("ai-websearch-native-toggle")
            .aiSettingsRowCard()

            Picker("兜底搜索引擎", selection: Binding(
                get: { ai.webSearchSettings.fallbackProvider },
                set: { ai.webSearchSettings.fallbackProvider = $0 }
            )) {
                ForEach(AIWebSearchFallbackKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            #if os(iOS)
            .pickerStyle(.navigationLink)
            #endif
            .accessibilityIdentifier("ai-websearch-fallback-picker")
            .aiSettingsRowCard()

            if ai.webSearchSettings.fallbackProvider == .tavily {
                #if os(macOS)
                LabeledContent("Tavily Key") {
                    HStack(spacing: 8) {
                        SecureField(
                            "Tavily Key",
                            text: $tavilyKeyDraft,
                            prompt: Text(hasTavilyKey ? "已保存，输入可更新" : "输入 Tavily API Key")
                        )
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                        .autocorrectionDisabled()
                        .onSubmit {
                            if tavilyDirty { commitTavilyKey() }
                        }
                        if tavilyDirty {
                            Button("保存") {
                                commitTavilyKey()
                            }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)
                        } else if hasTavilyKey {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.subheadline)
                                .foregroundStyle(.green)
                                .accessibilityLabel("Tavily 密钥已保存")
                        }
                    }
                }
                #else
                HStack(spacing: 10) {
                    Text("Tavily Key")
                    SecureField(
                        hasTavilyKey ? "已保存，输入可更新" : "输入 Tavily API Key",
                        text: $tavilyKeyDraft
                    )
                    .multilineTextAlignment(.trailing)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit {
                        if tavilyDirty { commitTavilyKey() }
                    }

                    if hasTavilyKey && !tavilyDirty {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.subheadline)
                            .foregroundStyle(.green)
                            .accessibilityLabel("Tavily 密钥已保存")
                    }
                }
                .aiSettingsRowCard()

                if tavilyDirty {
                    Button("保存 Tavily Key") {
                        commitTavilyKey()
                    }
                    .aiSettingsRowCard()
                }
                #endif
            } else if ai.webSearchSettings.fallbackProvider == .searxng {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SearXNG 实例地址")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("https://search.example.com", text: $searxngURLDraft)
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .onChange(of: searxngURLDraft) { _, newValue in
                            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                            if trimmed != ai.webSearchSettings.searxngBaseURL {
                                ai.webSearchSettings.searxngBaseURL = trimmed
                            }
                        }
                }
                .aiSettingsRowCard()
            }
        } header: {
            Text("联网寻源")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let tavilySaveFeedback {
                    Text(tavilySaveFeedback)
                }
                Text("AI 找到的订阅会先在本机实测校验，只有你确认预览后才会添加。")
            }
        }
    }

    // MARK: - 4. Privacy & Context

    private var privacySection: some View {
        Section {
            Toggle("允许读取追番台账", isOn: Binding(
                get: { ai.allowLibraryContext },
                set: { ai.allowLibraryContext = $0 }
            ))
            .accessibilityIdentifier("ai-privacy-library-toggle")
            .aiSettingsRowCard()

            Toggle("允许读取观看进度", isOn: Binding(
                get: { ai.allowProgressContext },
                set: { ai.allowProgressContext = $0 }
            ))
            .accessibilityIdentifier("ai-privacy-progress-toggle")
            .aiSettingsRowCard()
        } header: {
            Text("隐私与上下文")
        } footer: {
            Text("关闭后，看板娘将无法读取你的追番记录或当前已看集数。")
        }
    }

    // MARK: - 5. Player Companion & Bond Memories

    private var companionSection: some View {
        Section {
            #if os(macOS)
            HStack {
                Text("本地羁绊记忆")
                Spacer()
                Text(ai.memories.isEmpty ? "暂无" : "\(ai.memories.count) 条")
                    .foregroundStyle(.secondary)
                Button("管理…") {
                    showMemoriesSheet = true
                }
                .controlSize(.small)
                .accessibilityIdentifier("ai-memories-link")
            }
            .aiSettingsRowCard()
            #else
            NavigationLink {
                SharedAIMemoriesManagerView(ai: ai)
            } label: {
                LabeledContent("本地羁绊记忆", value: ai.memories.isEmpty ? "暂无" : "\(ai.memories.count) 条")
            }
            .accessibilityIdentifier("ai-memories-link")
            .aiSettingsRowCard()
            #endif

            Toggle("截帧前先确认", isOn: Binding(
                get: { ai.confirmBeforeSendingScreenshot },
                set: { ai.confirmBeforeSendingScreenshot = $0 }
            ))
            .accessibilityIdentifier("ai-screenshot-confirm-toggle")
            .aiSettingsRowCard()

            Toggle("播放器陪看微吐槽", isOn: Binding(
                get: { ai.watchAlongBubblesEnabled },
                set: { ai.watchAlongBubblesEnabled = $0 }
            ))
            .accessibilityIdentifier("ai-watchalong-toggle")
            .aiSettingsRowCard()
        } header: {
            Text("陪看与记忆")
        } footer: {
            Text("支持全局与单角色专属记忆；开启 SyncServer AI 同步后将自动跨端同步。陪看气泡按分集进度生成，不涉及弹幕。")
        }
    }

    // MARK: - 1.5. Multi-Slot Task Model Routing

    private var taskRoutingSection: some View {
        let readyProfiles = ai.profiles.filter { ai.isProfileReady($0) }
        return Section {
            Picker("轻量快模型", selection: Binding(
                get: { ai.lightweightProfileID ?? "" },
                set: { newID in
                    ai.setTaskRoutingSlot(.lightweight, profileID: newID.isEmpty ? nil : newID, modelID: nil)
                }
            )) {
                Text("跟随主聊模型（自动关思考）").tag("")
                ForEach(readyProfiles) { profile in
                    Text("\(profile.providerKind.displayName) · \(profile.modelID)").tag(profile.id)
                }
            }
            #if os(iOS)
            .pickerStyle(.navigationLink)
            #endif
            .accessibilityIdentifier("ai-lightweight-routing-picker")
            .aiSettingsRowCard()

            if let lightPID = ai.lightweightProfileID,
               let lightProfile = ai.profiles.first(where: { $0.id == lightPID }),
               lightProfile.effectiveModels.count > 1 {
                Picker("轻量指定模型", selection: Binding(
                    get: { ai.lightweightModelID ?? lightProfile.modelID },
                    set: { newModel in
                        ai.setTaskRoutingSlot(.lightweight, profileID: lightPID, modelID: newModel)
                    }
                )) {
                    ForEach(lightProfile.effectiveModels) { item in
                        Text(item.displayName).tag(item.id)
                    }
                }
                #if os(iOS)
                .pickerStyle(.navigationLink)
                #endif
                .aiSettingsRowCard()
            }

            Picker("故障备用模型", selection: Binding(
                get: { ai.fallbackProfileID ?? "" },
                set: { newID in
                    ai.setTaskRoutingSlot(.fallback, profileID: newID.isEmpty ? nil : newID, modelID: nil)
                }
            )) {
                Text("不启用").tag("")
                ForEach(readyProfiles) { profile in
                    Text("\(profile.providerKind.displayName) · \(profile.modelID)").tag(profile.id)
                }
            }
            #if os(iOS)
            .pickerStyle(.navigationLink)
            #endif
            .accessibilityIdentifier("ai-fallback-routing-picker")
            .aiSettingsRowCard()
        } header: {
            Text("多槽位任务路由")
        } footer: {
            Text("翻译、AI 聚合搜索与播放器微吐槽自动走轻量快模型并关闭深度思考；主模型遇限流或 5xx 时自动切一次备用模型。")
        }
    }

    // MARK: - 6.5. Token Usage Ledger

    private var usageLedgerSection: some View {
        let ledger = ai.usageLedger
        return Section {
            LabeledContent("累计调用", value: "\(ledger.totalRequests) 次 · \(Self.formattedTokenCount(ledger.totalTokens)) tokens")
                .aiSettingsRowCard()

            ForEach(AIUsageCategory.allCases) { category in
                let stat = ledger.summary(for: category)
                if stat.requestCount > 0 || stat.totalTokens > 0 {
                    LabeledContent(
                        category.title,
                        value: "\(stat.requestCount) 次 · \(Self.formattedTokenCount(stat.totalTokens))"
                    )
                    .aiSettingsRowCard()
                }
            }

            if ledger.totalRequests > 0 || ledger.totalTokens > 0 {
                Button("清零用量统计") {
                    ai.resetUsageLedger()
                }
                .accessibilityIdentifier("ai-reset-usage-button")
                .aiSettingsRowCard()
            }
        } header: {
            Text("用量统计")
        } footer: {
            Text("按功能分项记录本机累计请求次数与 Token 消耗（部分未返回 usage 字段的网关按字符数估算）。")
        }
    }

    private static func formattedTokenCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.2fM", Double(count) / 1_000_000)
        }
        if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000)
        }
        return "\(count)"
    }

    // MARK: - 5.5. AI Search (iOS & macOS)

    #if os(iOS) || os(macOS)
    private var aiSearchSection: some View {
        Section {
            Toggle("启用 AI 搜索", isOn: Binding(
                get: { ai.aiSearchEnabled },
                set: { ai.aiSearchEnabled = $0 }
            ))
            .accessibilityIdentifier("ai-search-enabled-toggle")
            .aiSettingsRowCard()

            HStack {
                Text("本地联想缓存")
                Spacer()
                Text(ai.aiSearchCacheCount == 0 ? "暂无" : "\(ai.aiSearchCacheCount) 条")
                    .foregroundStyle(.secondary)
                if ai.aiSearchCacheCount > 0 {
                    Button("清空") {
                        ai.clearAISearchCache()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .accessibilityIdentifier("ai-search-clear-cache-button")
                }
            }
            .aiSettingsRowCard()
        } header: {
            Text("智能搜索")
        } footer: {
            Text("开启后，搜索页结果最顶端会多出一行「AI 搜索结果」，可按声优中文名/称号、厂牌简称或番剧梗联想并核验真实站内条目。")
        }
    }
    #endif

    // MARK: - 6. Metadata Japanese-to-Chinese Translation

    private var translationSection: some View {
        let stats = ai.translationCacheStats()
        return Section {
            Toggle("自动翻译日文资料", isOn: Binding(
                get: { ai.autoTranslateForeignMetadata },
                set: { ai.autoTranslateForeignMetadata = $0 }
            ))
            .accessibilityIdentifier("ai-translation-auto-toggle")
            .aiSettingsRowCard()

            LabeledContent("本地译文缓存", value: stats.count == 0 ? "暂无" : "\(stats.count) 条 · \(stats.formattedSize)")
                .accessibilityIdentifier("ai-translation-cache-stats")
                .aiSettingsRowCard()
        } header: {
            Text("资料翻译")
        } footer: {
            Text("覆盖简介、分集标题、角色与厂牌资料；译文缓存在本机，不会重复扣费。")
        }
    }

    // MARK: - 7. Advanced (Collapsed by Default)

    @ViewBuilder
    private var advancedSection: some View {
        if activeProfile.providerKind != .appleFoundation {
            Section {
                DisclosureGroup("自定义接口与模型", isExpanded: $showAdvanced) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("接口地址")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if !activeProfile.providerKind.defaultBaseURL.isEmpty,
                               baseURLDraft != activeProfile.providerKind.defaultBaseURL {
                                Button("恢复默认") {
                                    let def = activeProfile.providerKind.defaultBaseURL
                                    baseURLDraft = def
                                    ai.updateActiveProfile { $0.baseURL = def }
                                }
                                .font(.caption)
                            }
                        }
                        TextField(activeProfile.providerKind.defaultBaseURL, text: $baseURLDraft)
                            #if os(iOS)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            #endif
                            .autocorrectionDisabled()
                            .onChange(of: baseURLDraft) { _, newValue in
                                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                let resolved = (trimmed.isEmpty && activeProfile.providerKind != .customOpenAI)
                                    ? activeProfile.providerKind.defaultBaseURL
                                    : trimmed
                                if resolved != activeProfile.baseURL {
                                    ai.updateActiveProfile { $0.baseURL = resolved }
                                }
                            }
                            .accessibilityIdentifier("ai-base-url-field")
                    }
                    .padding(.vertical, 2)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("手动指定模型 ID")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            TextField("例如 deepseek-flash", text: $customModelDraft)
                                #if os(iOS)
                                .textInputAutocapitalization(.never)
                                #endif
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("ai-custom-model-field")

                            Button("应用") {
                                let trimmed = customModelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty else { return }
                                ai.updateActiveProfile { $0.modelID = trimmed }
                            }
                            .disabled(
                                customModelDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || customModelDraft.trimmingCharacters(in: .whitespacesAndNewlines) == activeProfile.modelID
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
                .aiSettingsRowCard()
            } footer: {
                if showAdvanced {
                    Text("仅在使用中转网关、本地 Ollama 或尚未收录的新模型时需要调整。")
                }
            }
        }
    }

    // MARK: - 8. Data & Reset

    private var resetSection: some View {
        let hasTavilyKey = ai.tavilyAPIKey() != nil
        let translationCount = ai.translationCacheStats().count

        return Section {
            #if os(macOS)
            if hasSavedKey {
                LabeledContent("\(activeProfile.providerKind.displayName) API Key") {
                    Button("移除密钥", role: .destructive) {
                        showClearKeyConfirm = true
                    }
                    .controlSize(.small)
                    .accessibilityIdentifier("ai-clear-key-button")
                }
            }

            if hasTavilyKey {
                LabeledContent("Tavily API Key") {
                    Button("移除密钥", role: .destructive) {
                        ai.clearTavilyAPIKey()
                        tavilySaveFeedback = "已移除 Tavily 密钥。"
                    }
                    .controlSize(.small)
                }
            }

            LabeledContent("对话记录") {
                Button("清空全部对话", role: .destructive) {
                    showClearHistoryConfirm = true
                }
                .controlSize(.small)
                .disabled(ai.conversations.isEmpty && ai.messages.isEmpty)
                .accessibilityIdentifier("ai-clear-history-button")
            }

            LabeledContent("译文缓存") {
                Button("清空译文缓存", role: .destructive) {
                    showClearTranslationsConfirm = true
                }
                .controlSize(.small)
                .disabled(translationCount == 0)
                .accessibilityIdentifier("ai-translation-clear-button")
            }
            #else
            if hasSavedKey {
                Button("移除 \(activeProfile.providerKind.displayName) API Key", role: .destructive) {
                    showClearKeyConfirm = true
                }
                .accessibilityIdentifier("ai-clear-key-button")
                .aiSettingsRowCard()
            }

            if hasTavilyKey {
                Button("移除 Tavily API Key", role: .destructive) {
                    ai.clearTavilyAPIKey()
                    tavilySaveFeedback = "已移除 Tavily 密钥。"
                }
                .aiSettingsRowCard()
            }

            Button("清空全部对话记录", role: .destructive) {
                showClearHistoryConfirm = true
            }
            .disabled(ai.conversations.isEmpty && ai.messages.isEmpty)
            .accessibilityIdentifier("ai-clear-history-button")
            .aiSettingsRowCard()

            Button("清空译文缓存", role: .destructive) {
                showClearTranslationsConfirm = true
            }
            .disabled(translationCount == 0)
            .accessibilityIdentifier("ai-translation-clear-button")
            .aiSettingsRowCard()
            #endif
        } header: {
            Text("数据与重置")
        } footer: {
            Text("删除后的密钥、对话记录与译文缓存无法恢复。")
        }
    }

    // MARK: - Helpers

    private func capabilityPill(_ title: String, supported: Bool) -> some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Capsule()
                    .fill(supported ? Color.primary.opacity(0.08) : Color.secondary.opacity(0.05))
            )
            .foregroundStyle(supported ? Color.primary : Color.secondary.opacity(0.45))
    }

    private func syncDraftsFromActiveProfile() {
        let profile = activeProfile
        apiKeyDraft = ""
        baseURLDraft = profile.baseURL
        customModelDraft = profile.modelID
        tavilyKeyDraft = ""
        searxngURLDraft = ai.webSearchSettings.searxngBaseURL
        keySaveFeedback = nil
        tavilySaveFeedback = nil
        showAdvanced = profile.providerKind == .customOpenAI
            || profile.providerKind == .ollama
            || profile.baseURL != profile.providerKind.defaultBaseURL
    }

    private func commitTavilyKey() {
        if let err = ai.saveTavilyAPIKey(tavilyKeyDraft) {
            tavilySaveFeedback = err
        } else {
            tavilyKeyDraft = ""
            tavilySaveFeedback = "已加密保存至系统钥匙串。"
        }
    }

    @discardableResult
    private func commitAPIKey() -> Bool {
        if let err = ai.saveAPIKey(apiKeyDraft, for: activeProfile) {
            ai.connectionResult = nil
            keySaveFeedback = "保存失败：\(err)"
            return false
        } else {
            apiKeyDraft = ""
            keySaveFeedback = "已加密保存至系统钥匙串。"
            return true
        }
    }
}

// MARK: - Shared iOS Chrome

private struct SharedAISettingsTitleModifier: ViewModifier {
    let title: String
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.navigationTitle(title)
        } else {
            content
        }
    }
}

private struct AISettingsPageChrome: ViewModifier {
    #if os(iOS)
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .scrollContentBackground(.hidden)
            .background(
                IOSAIGlassStage(
                    scheme: scheme,
                    pureBlack: pureBlack,
                    reduceTransparency: reduceTransparency
                )
            )
            .toolbarBackground(.hidden, for: .navigationBar)
        #else
        content
        #endif
    }
}

private struct AISettingsRowCard: ViewModifier {
    #if os(iOS)
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
        content.listRowBackground(
            IOSAICardTone.row(scheme: scheme, reduceTransparency: reduceTransparency)
        )
        #else
        content
        #endif
    }
}

private extension View {
    func aiSettingsPageChrome() -> some View {
        modifier(AISettingsPageChrome())
    }

    func aiSettingsRowCard() -> some View {
        modifier(AISettingsRowCard())
    }
}

/// Native Form editor for viewing, adding, editing, and clearing local AI bond memories.
struct SharedAIMemoriesManagerView: View {
    @Bindable var ai: AICompanionModel
    var showsNavigationTitle: Bool = true
    @State private var newContent = ""
    @State private var newCategory = "口味偏好"
    @State private var newPersonaOnly = false
    @State private var editingMemoryID: String?
    @State private var showClearConfirm = false

    private let categories = ["口味偏好", "本命角色", "雷区", "通用"]

    var body: some View {
        Form {
            Section(editingMemoryID == nil ? "手动添加一条记忆" : "编辑选中的记忆") {
                Picker("分类", selection: $newCategory) {
                    ForEach(categories, id: \.self) { cat in
                        Text(cat).tag(cat)
                    }
                }
                .aiSettingsRowCard()

                Toggle("仅「\(ai.activePersona.name)」专属记忆", isOn: $newPersonaOnly)
                    .aiSettingsRowCard()

                #if os(macOS)
                TextField("内容", text: $newContent, prompt: Text("记录口味、雷区或偏好"))
                #else
                TextField("记录口味、雷区或偏好", text: $newContent)
                    .aiSettingsRowCard()
                #endif

                HStack {
                    Button(editingMemoryID == nil ? "保存记忆" : "更新记忆") {
                        if ai.addOrUpdateMemory(
                            content: newContent,
                            category: newCategory,
                            id: editingMemoryID,
                            personaID: newPersonaOnly ? ai.activePersona.id : nil,
                            sourceHint: "手动记录"
                        ) != nil {
                            newContent = ""
                            newPersonaOnly = false
                            editingMemoryID = nil
                        }
                    }
                    #if os(macOS)
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    #else
                    .buttonStyle(.borderless)
                    #endif
                    .disabled(newContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if editingMemoryID != nil {
                        Spacer()
                        Button("取消编辑", role: .cancel) {
                            editingMemoryID = nil
                            newContent = ""
                            newPersonaOnly = false
                        }
                        #if os(macOS)
                        .controlSize(.small)
                        #else
                        .buttonStyle(.borderless)
                        #endif
                    }
                }
                .aiSettingsRowCard()
            }

            Section("已保存的羁绊记忆（\(ai.memories.count)/60）") {
                if ai.memories.isEmpty {
                    Text("暂无记忆。聊天中告诉我你的口味或雷区，或直接在上方手动记录。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .aiSettingsRowCard()
                } else {
                    ForEach(ai.memories) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Button {
                                editingMemoryID = item.id
                                newCategory = categories.contains(item.category) ? item.category : "通用"
                                newContent = item.content
                                newPersonaOnly = item.personaID != nil
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(item.category)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                        if item.isPinned {
                                            Label("已锁定", systemImage: "pin.fill")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(SharedAITheme.accent)
                                        }
                                        if let pid = item.personaID {
                                            let owner = ai.personas.first(where: { $0.id == pid })?.name ?? "角色专属"
                                            Text("仅 \(owner)")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        if let hint = item.sourceHint, !hint.isEmpty {
                                            Text("· \(hint)")
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Text(item.content)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                ai.toggleMemoryPin(item.id)
                            } label: {
                                Image(systemName: item.isPinned ? "pin.fill" : "pin")
                                    .font(.caption)
                                    .foregroundStyle(item.isPinned ? SharedAITheme.accent : .secondary)
                            }
                            .buttonStyle(.plain)
                            .help(item.isPinned ? "取消锁定" : "锁定记忆（优先召回且不自动淘汰）")
                            .accessibilityLabel(item.isPinned ? "取消锁定记忆" : "锁定记忆")

                            Button(role: .destructive) {
                                if editingMemoryID == item.id {
                                    editingMemoryID = nil
                                    newContent = ""
                                    newPersonaOnly = false
                                }
                                ai.deleteMemory(item.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("删除记忆")
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                if editingMemoryID == item.id {
                                    editingMemoryID = nil
                                    newContent = ""
                                }
                                ai.deleteMemory(item.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                        .aiSettingsRowCard()
                    }
                }
            }

            if !ai.memories.isEmpty {
                Section {
                    Button("清空全部羁绊记忆", role: .destructive) {
                        showClearConfirm = true
                    }
                    .aiSettingsRowCard()
                }
            }
        }
        .formStyle(.grouped)
        .aiSettingsPageChrome()
        .modifier(SharedAISettingsTitleModifier(title: "本地羁绊记忆", enabled: showsNavigationTitle))
        .confirmationDialog("清空全部羁绊记忆？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空全部", role: .destructive) {
                editingMemoryID = nil
                newContent = ""
                ai.clearAllMemories()
            }
            Button("取消", role: .cancel) {}
        }
    }
}
