import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// 服务与连接: one service per row, each opening its own detail page.
struct IntegrationSettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        SettingsPage(
            title: "服务与连接",
            subtitle: "凭据与资料线路。",
            footnote: "已保存不等于连接正常，需单独检查。"
        ) {
            SettingsPanel {
                SettingsGroup(title: "Bangumi") {
                    SettingsNavRow(
                        title: "账号",
                        value: bangumiAccountValue,
                        identifier: "services-bangumi-account",
                        route: .bangumiAuth
                    )
                    SettingsDestinationRow(
                        title: "公开资料线路",
                        value: model.bangumiRouteLabel,
                        identifier: "services-bangumi-route"
                    ) {
                        BangumiRouteSettingsView(model: model)
                    }
                }
                SettingsGroup(title: "图片与弹幕") {
                    SettingsDestinationRow(
                        title: ServiceConnectionCheckModel.Service.tmdb.title,
                        value: model.serviceConfigurationState(.tmdb).title,
                        identifier: "services-link-tmdb"
                    ) {
                        TMDBServiceDetailView(model: model)
                    }
                    SettingsDestinationRow(
                        title: ServiceConnectionCheckModel.Service.danmaku.title,
                        value: model.serviceConfigurationState(.danmaku).title,
                        identifier: "services-link-danmaku"
                    ) {
                        DanmakuServiceDetailView(model: model)
                    }
                }
                SettingsGroup(title: "多端同步") {
                    SettingsDestinationRow(
                        title: "进度与历史同步",
                        value: model.progressSyncOverviewValue,
                        identifier: "services-link-progress-sync"
                    ) {
                        ProgressSyncSettingsView(model: model)
                    }
                }
                if let error = TVCredentialStore.lastProvisioningError {
                    SettingsGroup {
                        SettingsNote(error, isWarning: true, identifier: "services-provisioning-error")
                    }
                }
            }
        }
        .id(model.serviceConfigurationRevision)
    }

    private var bangumiAccountValue: String {
        if model.isBangumiSignedIn { return "已登录" }
        if model.accountSessionExpired { return "授权已过期" }
        return "未登录"
    }
}

private struct ServiceDetailLayout<Actions: View, Help: View>: View {
    let title: String
    let subtitle: String
    let configurationState: ServiceConfigurationState
    let checkState: ServiceConnectionCheckModel.State
    let checkSummary: String
    let checkDetail: String?
    @ViewBuilder var actions: () -> Actions
    @ViewBuilder var help: () -> Help

    var body: some View {
        SettingsPage(
            title: title,
            subtitle: subtitle,
            footnote: "凭据在本机钥匙串；检查不改收藏或播放记录。"
        ) {
            SettingsPanel {
                SettingsGroup(title: "状态") {
                    SettingsValueRow(title: "凭据", value: configurationState.title)
                    SettingsValueRow(
                        title: "连接检查",
                        value: checkSummary,
                        isWarning: checkWarning
                    )
                    if case .checking = checkState {
                        SettingsRowChrome {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text("正在检查…")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let checkDetail {
                        SettingsNote(checkDetail, isWarning: checkWarning, identifier: "service-check-detail")
                    }
                }
                SettingsGroup(
                    footer: configurationState.isConfigured ? nil : "先保存凭据再检查连接。"
                ) {
                    actions()
                }
                SettingsGroup(title: "帮助") {
                    help()
                }
            }
        }
    }

    private var checkWarning: Bool {
        if case .result(let result) = checkState { return !result.isSuccess }
        return false
    }
}

struct TMDBServiceDetailView: View {
    @Bindable var model: AppModel

    private var service: ServiceConnectionCheckModel.Service { .tmdb }

    private var subtitleText: String {
        if model.serviceConfigurationState(service) == .builtIn {
            return "已内置云端服务，开箱即用。如需使用自己的 TMDB Token 可在下方高级覆盖。"
        }
        return "为缺少剧照的条目补充图片。公开图片对应表优先，缺失时才使用这里的 Token。"
    }

    var body: some View {
        ServiceDetailLayout(
            title: "TMDB 图片",
            subtitle: subtitleText,
            configurationState: model.serviceConfigurationState(service),
            checkState: model.serviceCheckState(service),
            checkSummary: model.serviceCheckSummary(service),
            checkDetail: model.serviceCheckDetail(service),
            actions: {
                SettingsChoiceLink(
                    title: "资料语言",
                    valueText: model.tmdbLanguageTitle,
                    options: [
                        SettingsChoice(
                            title: "跟随系统",
                            detail: TMDBLanguage.fromLocale(),
                            value: "system"
                        )
                    ] + TMDBLanguage.options.map {
                        SettingsChoice(title: $0.title, detail: $0.code, value: $0.code)
                    },
                    selection: Binding(
                        get: { model.tmdbLanguageFollowsSystem ? "system" : model.tmdbLanguage },
                        set: { model.tmdbLanguage = $0 }
                    ),
                    footer: "未手动选择时跟随系统语言（与 izuko 相同）。切换后会按新语言重取 TMDB 分季资料；剧照路径本身与语言无关。"
                )
                .accessibilityIdentifier("service-tmdb-language")
                SettingsDestinationRow(
                    title: model.serviceConfigurationState(service) == .builtIn ? "自定义凭据（高级）" : "更新凭据",
                    detail: "只更新 TMDB Token，不修改弹弹play",
                    identifier: "service-tmdb-edit"
                ) {
                    TMDBTokenEditor(model: model)
                }
                SettingsDestinationRow(
                    title: "自建加速域名",
                    value: model.tmdbRelaySummary,
                    detail: "可选填写自建反代，留空走默认路线",
                    identifier: "service-tmdb-relay"
                ) {
                    TMDBRelayEditor(model: model)
                }
                if model.tmdbConfigurationState == .saved && model.hasBuiltInTMDB {
                    SettingsActionRow(
                        title: "恢复内置服务",
                        destructive: true,
                        identifier: "service-tmdb-clear-override"
                    ) {
                        do {
                            try model.clearTMDBCredentials()
                            model.showToast("TMDB 已恢复内置服务")
                        } catch {
                            model.showToast((error as? any LocalizedError)?.errorDescription ?? "无法恢复内置服务")
                        }
                    }
                }
                checkButton
            },
            help: {
                SettingsNote("用途：搜索缺失封面/剧照。它不是播放源，也不会替代 Bangumi 条目资料。")
                SettingsValueRow(title: "Token 来源", value: "themoviedb.org/settings/api")
                SettingsNote("凭据存在不代表图片一定补齐：没有对应条目时仍会显示占位图。")
            }
        )
    }

    private var checkButton: some View {
        SettingsActionRow(
            title: checkButtonTitle,
            identifier: "service-tmdb-check",
            enabled: model.serviceConfigurationState(service).isConfigured
        ) {
            if model.serviceChecks.isChecking(service) {
                model.serviceChecks.cancel(service)
            } else {
                model.startServiceCheck(service)
            }
        }
    }

    private var checkButtonTitle: String {
        model.serviceChecks.isChecking(service) ? "取消检查" : "检查连接"
    }
}

struct DanmakuServiceDetailView: View {
    @Bindable var model: AppModel

    private var service: ServiceConnectionCheckModel.Service { .danmaku }

    private var subtitleText: String {
        if model.serviceConfigurationState(service) == .builtIn {
            return "已内置云端弹幕服务，开箱即用。如需使用自己的 AppId/AppSecret 可在下方高级覆盖。"
        }
        return "读取真实弹幕。未配置时弹幕不可用，但不会阻止视频播放。"
    }

    var body: some View {
        ServiceDetailLayout(
            title: "弹弹play",
            subtitle: subtitleText,
            configurationState: model.serviceConfigurationState(service),
            checkState: model.serviceCheckState(service),
            checkSummary: model.serviceCheckSummary(service),
            checkDetail: model.serviceCheckDetail(service),
            actions: {
                SettingsDestinationRow(
                    title: model.serviceConfigurationState(service) == .builtIn ? "自定义凭据（高级）" : "更新凭据",
                    detail: "AppId 与 AppSecret，不修改 TMDB",
                    identifier: "service-danmaku-edit"
                ) {
                    DanmakuCredentialEditor(model: model)
                }
                if model.danmakuConfigurationState == .saved && model.hasBuiltInDanmaku {
                    SettingsActionRow(
                        title: "恢复内置服务",
                        destructive: true,
                        identifier: "service-danmaku-clear-override"
                    ) {
                        do {
                            try model.clearDanmakuCredentials()
                            model.showToast("弹弹play 已恢复内置服务")
                        } catch {
                            model.showToast((error as? any LocalizedError)?.errorDescription ?? "无法恢复内置服务")
                        }
                    }
                }
                checkButton
            },
            help: {
                SettingsNote("用途：按 Bangumi 映射或标题匹配读取本集弹幕；匹配与偏移在详情页或播放器内调整。")
                SettingsValueRow(title: "接口说明", value: "doc.dandanplay.com/open")
                SettingsNote("检查连接只发一次公开检索，不读取你的观看记录；额度受限时按服务提示稍后再试。")
            }
        )
    }

    private var checkButton: some View {
        SettingsActionRow(
            title: checkButtonTitle,
            identifier: "service-danmaku-check",
            enabled: model.serviceConfigurationState(service).isConfigured
        ) {
            if model.serviceChecks.isChecking(service) {
                model.serviceChecks.cancel(service)
            } else {
                model.startServiceCheck(service)
            }
        }
    }

    private var checkButtonTitle: String {
        model.serviceChecks.isChecking(service) ? "取消检查" : "检查连接"
    }
}

struct TMDBTokenEditor: View {
    @Bindable var model: AppModel
    @State private var token = ""
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsPage(
            title: "TMDB Token",
            subtitle: "只更新 TMDB 这一项。弹弹play 的 AppId 与 AppSecret 保持原样。",
            footnote: "已保存的 Token 不会回显；除非保存成功，现有配置和上次检查结果都会保留。"
        ) {
            SettingsPanel {
                SettingsGroup(footer: "粘贴 token 原文，不加 Bearer 前缀。") {
                    SettingsSecureField(
                        title: "Token",
                        placeholder: "粘贴 Read Access Token",
                        text: $token,
                        identifier: "service-tmdb-token"
                    )
                }
                if let error {
                    SettingsGroup {
                        SettingsNote(error, isWarning: true, identifier: "service-tmdb-error")
                    }
                }
                SettingsGroup(
                    footer: model.tmdbConfigurationState == .saved
                        ? "这台电视已经保存过 TMDB Token；填写新值才会替换。"
                        : "首次配置需要填写 Token。"
                ) {
                    SettingsActionRow(
                        title: "保存到这电视",
                        identifier: "service-tmdb-save",
                        enabled: !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
                        save()
                    }
                }
            }
        }
    }

    private func save() {
        error = nil
        do {
            try model.saveTMDBToken(token)
            token = ""
            model.showToast("TMDB Token 已保存")
            dismiss()
        } catch {
            self.error = (error as? any LocalizedError)?.errorDescription ?? "无法保存 TMDB Token"
        }
    }
}

struct TMDBRelayEditor: View {
    @Bindable var model: AppModel
    @State private var hostDraft = ""
    @State private var keyDraft = ""
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsPage(
            title: "TMDB 自建加速",
            subtitle: "可选配置自己的 TMDB 反代域名与口令；留空即使用官方直连。",
            footnote: "只影响本台 Apple TV 的 TMDB 接口与图片线路；已保存口令不会回显，留空保存域名将保留原口令。"
        ) {
            SettingsPanel {
                SettingsGroup(footer: "只填域名，例如 tmdb.example.com（无需 https:// 或路径）。") {
                    SettingsField(
                        title: "加速域名",
                        placeholder: "tmdb.example.com（留空恢复官方）",
                        text: $hostDraft,
                        identifier: "service-tmdb-relay-host",
                        autocapitalization: .none,
                        disableAutocorrection: true
                    )
                    SettingsSecureField(
                        title: "加速口令（可选）",
                        placeholder: "粘贴访问口令（留空保持已存）",
                        text: $keyDraft,
                        identifier: "service-tmdb-relay-key"
                    )
                }
                if let error {
                    SettingsGroup {
                        SettingsNote(error, isWarning: true, identifier: "service-tmdb-relay-error")
                    }
                }
                SettingsGroup(
                    footer: model.tmdbRelayHost.isEmpty
                        ? "当前使用 TMDB 官方直连。"
                        : "当前加速路线：\(model.tmdbRelayHost)"
                ) {
                    SettingsActionRow(
                        title: "保存加速设置",
                        identifier: "service-tmdb-relay-save"
                    ) {
                        save()
                    }
                    if !model.tmdbRelayHost.isEmpty {
                        SettingsActionRow(
                            title: "清除并恢复官方直连",
                            identifier: "service-tmdb-relay-reset"
                        ) {
                            resetToOfficial()
                        }
                    }
                }
            }
        }
        .onAppear {
            hostDraft = model.tmdbRelayHost
        }
    }

    private func save() {
        error = nil
        do {
            try model.saveTMDBRelay(host: hostDraft, accessKey: keyDraft)
            keyDraft = ""
            model.showToast(model.tmdbRelayHost.isEmpty ? "已恢复 TMDB 官方直连" : "TMDB 自建加速已保存")
            dismiss()
        } catch {
            self.error = (error as? any LocalizedError)?.errorDescription ?? "无法保存 TMDB 加速设置"
        }
    }

    private func resetToOfficial() {
        error = nil
        do {
            try model.saveTMDBRelay(host: "", accessKey: "")
            hostDraft = ""
            keyDraft = ""
            model.showToast("已恢复 TMDB 官方直连")
            dismiss()
        } catch {
            self.error = (error as? any LocalizedError)?.errorDescription ?? "无法恢复官方直连"
        }
    }
}

struct DanmakuCredentialEditor: View {
    @Bindable var model: AppModel
    @State private var appID = ""
    @State private var secret = ""
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsPage(
            title: "弹弹play 凭据",
            subtitle: "只更新弹弹play 的 AppId 与 AppSecret。TMDB Token 保持原样。",
            footnote: "已保存的字段不会回显；留空表示保留该字段，保存失败不会删除已有配置。"
        ) {
            SettingsPanel {
                SettingsGroup(footer: "首次配置需要同时填写 AppId 与 AppSecret。") {
                    SettingsField(
                        title: "AppId",
                        placeholder: "粘贴 AppId",
                        text: $appID,
                        identifier: "service-danmaku-appid",
                        autocapitalization: .none,
                        disableAutocorrection: true
                    )
                    SettingsSecureField(
                        title: "AppSecret",
                        placeholder: "粘贴 AppSecret",
                        text: $secret,
                        identifier: "service-danmaku-secret"
                    )
                }
                if let error {
                    SettingsGroup {
                        SettingsNote(error, isWarning: true, identifier: "service-danmaku-error")
                    }
                }
                SettingsGroup(
                    footer: model.danmakuConfigurationState == .saved
                        ? "这台电视已经保存过弹弹play 凭据；填写新值才会替换。"
                        : "首次配置需要同时填写两项。"
                ) {
                    SettingsActionRow(
                        title: "保存到这电视",
                        identifier: "service-danmaku-save",
                        enabled: !draftsEmpty
                    ) {
                        save()
                    }
                }
            }
        }
    }

    private var draftsEmpty: Bool {
        appID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() {
        error = nil
        do {
            try model.saveDanmakuCredentials(appID: appID, secret: secret)
            appID = ""; secret = ""
            model.showToast("弹弹play 凭据已保存")
            dismiss()
        } catch {
            self.error = (error as? any LocalizedError)?.errorDescription ?? "无法保存弹弹play 凭据"
        }
    }
}

struct ProgressSyncSettingsView: View {
    @Bindable var model: AppModel
    @State private var enabled = false
    @State private var primaryURL = ""
    @State private var fallbackURL = ""
    @State private var token = ""
    @State private var error: String?
    @State private var confirmHistoryImport = false
    @State private var confirmBangumiResync = false
    @State private var confirmDiscardFailed = false
    @State private var confirmEnableAIAPIKeySync = false
    @State private var confirmClearRemoteAIAPIKeys = false

    private var isSyncBusy: Bool {
        model.isSyncingAll || model.progressSyncInFlight || model.preferenceSyncInFlight || model.syncBusy
    }

    var body: some View {
        SettingsPage(
            title: "同步中心",
            subtitle: "统一管理 Bangumi 追番策略与 SyncServer 跨端进度和偏好同步，未配置或离线不影响本机使用。",
            footnote: "口令保存在本机钥匙串；视觉 UI 与弹幕排版始终保留在本机，更换服务器地址或停用同步不会删除本机记录。"
        ) {
            SettingsPanel {
                SettingsGroup(title: "同步总览") {
                    SettingsValueRow(
                        title: "同步账号",
                        value: accountLabel,
                        isWarning: model.progressSyncUserKey == nil
                    )
                    SettingsValueRow(
                        title: "Bangumi 追番",
                        value: model.syncStatus,
                        isWarning: model.bangumiHasAnySyncIssue || model.bangumiPendingSyncCount > 0
                    )
                    if let accountError = model.accountError {
                        SettingsNote("Bangumi 拉取失败：\(accountError)", isWarning: true, identifier: "sync-bangumi-account-error")
                    }
                    let pendingItems = model.bangumiPendingIntentDisplays
                    if !pendingItems.isEmpty {
                        SettingsValueRow(title: "待同步队列", value: "\(pendingItems.count) 项", isWarning: model.bangumiHasSyncFailure)
                        ForEach(pendingItems.prefix(3)) { item in
                            SettingsNote(
                                "\(item.title) · \(item.detail)",
                                isWarning: item.isBlocked || model.bangumiHasSyncFailure
                            )
                        }
                    }
                    SettingsValueRow(
                        title: "跨端进度",
                        value: model.progressSyncStatusSummary,
                        isWarning: model.progressSyncState.lastError != nil
                    )
                    SettingsValueRow(
                        title: "跨端偏好",
                        value: model.preferenceSyncStatusSummary,
                        isWarning: model.preferenceSyncState.lastError != nil
                    )
                    SettingsActionRow(
                        title: isSyncBusy ? "正在同步全部…" : "立即同步全部",
                        symbol: "arrow.triangle.2.circlepath",
                        identifier: "progress-sync-now",
                        enabled: !isSyncBusy && model.isBangumiSignedIn
                    ) {
                        Task { await model.syncAll(trigger: .manual) }
                    }
                    if model.progressSyncChecking {
                        SettingsRowChrome {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text("正在测试连接…")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let message = model.progressSyncCheckMessage {
                        SettingsNote(
                            message,
                            isWarning: model.progressSyncCheckWarning,
                            identifier: "progress-sync-check-result"
                        )
                    }
                }

                SettingsGroup(
                    title: "Bangumi 追番策略",
                    footer: "观看未收藏或「想看」作品时先自动加入「在看」，再写回分集已看，避免 Bangumi 接口拒绝。"
                ) {
                    SettingsToggleRow(
                        title: "未收藏观看自动加入「在看」",
                        isOn: $model.bangumiSyncPolicy.autoCollectOnWatch,
                        identifier: "sync-policy-auto-collect"
                    )
                    SettingsToggleRow(
                        title: "「想看 / 搁置」观看自动转「在看」",
                        isOn: $model.bangumiSyncPolicy.autoAdvanceToWatching,
                        identifier: "sync-policy-auto-advance"
                    )
                    SettingsToggleRow(
                        title: "看完全部正片自动标记「看过」",
                        isOn: $model.bangumiSyncPolicy.autoCompleteWhenAllWatched,
                        identifier: "sync-policy-auto-complete"
                    )
                    SettingsChoiceLink(
                        title: "自动标已看阈值",
                        valueText: model.bangumiSyncPolicy.thresholdLabel,
                        options: [
                            SettingsChoice(title: "90%（默认）", value: 90),
                            SettingsChoice(title: "80%", value: 80),
                            SettingsChoice(title: "关闭自动标记", value: 0)
                        ],
                        selection: $model.bangumiSyncPolicy.watchThresholdPercent
                    )
                    SettingsActionRow(
                        title: "从 Bangumi 重新拉取全部数据",
                        symbol: "arrow.clockwise.circle",
                        identifier: "sync-bangumi-resync-all",
                        enabled: !isSyncBusy && model.isBangumiSignedIn
                    ) {
                        confirmBangumiResync = true
                    }
                    if model.bangumiFailedSyncCount > 0 {
                        SettingsActionRow(
                            title: "清理 \(model.bangumiFailedSyncCount) 条失败队列项",
                            destructive: true,
                            identifier: "sync-bangumi-discard-failed"
                        ) {
                            confirmDiscardFailed = true
                        }
                    }
                }

                SettingsGroup(
                    title: "跨端同步内容（SyncServer）",
                    footer: "外观主题、弹幕字号/透明度/区域/密度与网络线路始终保留在本机；API Key 默认不同步，开启后仅存放在你的自建同步服务器。"
                ) {
                    SettingsToggleRow(
                        title: "播放进度、历史与继续观看",
                        isOn: $model.syncCategories.syncProgress,
                        identifier: "sync-cat-progress"
                    )
                    SettingsToggleRow(
                        title: "片源配置、排序与选源记忆",
                        isOn: $model.syncCategories.syncSources,
                        identifier: "sync-cat-sources"
                    )
                    SettingsToggleRow(
                        title: "弹幕匹配、偏移与屏蔽规则",
                        isOn: $model.syncCategories.syncDanmaku,
                        identifier: "sync-cat-danmaku"
                    )
                    SettingsToggleRow(
                        title: "播放习惯、音轨字幕与追番策略",
                        isOn: $model.syncCategories.syncBehavior,
                        identifier: "sync-cat-behavior"
                    )
                    SettingsToggleRow(
                        title: "搜索历史",
                        isOn: $model.syncCategories.syncSearchHistory,
                        identifier: "sync-cat-search"
                    )
                    SettingsToggleRow(
                        title: "看板娘人设、记忆、AI 偏好与译文缓存",
                        isOn: $model.syncCategories.syncAIConfig,
                        identifier: "sync-cat-ai-config"
                    )
                    SettingsToggleRow(
                        title: "看板娘对话记录（不含原图）",
                        isOn: $model.syncCategories.syncAIChatHistory,
                        identifier: "sync-cat-ai-chat"
                    )
                    SettingsToggleRow(
                        title: "同步 AI API Key（默认关闭）",
                        isOn: Binding(
                            get: { model.syncCategories.syncAIAPIKeys },
                            set: { newValue in
                                if newValue {
                                    confirmEnableAIAPIKeySync = true
                                } else {
                                    model.syncCategories.syncAIAPIKeys = false
                                }
                            }
                        ),
                        identifier: "sync-cat-ai-api-keys"
                    )
                    if model.syncCategories.syncAIAPIKeys {
                        let risk = model.aiAPIKeySyncRiskAssessment
                        SettingsNote(
                            risk.summary,
                            isWarning: risk.isElevated,
                            identifier: "sync-ai-api-keys-risk-note"
                        )
                    }
                    if model.progressSyncConfig.isEnabled
                        && model.progressSyncConfig.isConfigured
                        && model.progressSyncUserKey != nil
                        && (model.syncCategories.syncAIAPIKeys || model.hasRemoteAIAPIKeysAvailable) {
                        SettingsActionRow(
                            title: "清除同步服务器上的 AI API Key",
                            detail: "仅擦除云端记录，保留本机钥匙串",
                            symbol: "key.slash",
                            destructive: true,
                            identifier: "sync-clear-remote-ai-keys",
                            enabled: !isSyncBusy
                        ) {
                            confirmClearRemoteAIAPIKeys = true
                        }
                    }
                }

                SettingsGroup(
                    title: "服务器配置",
                    footer: "支持 http:// 局域网或 https:// 云端地址。备用地址留空表示仅使用主地址。"
                ) {
                    SettingsToggleRow(
                        title: "启用多端进度与偏好同步",
                        isOn: $enabled,
                        identifier: "progress-sync-enabled"
                    )
                    SettingsField(
                        title: "主服务器地址",
                        placeholder: "https://sync.example.com",
                        text: $primaryURL,
                        identifier: "progress-sync-url",
                        autocapitalization: .none,
                        disableAutocorrection: true
                    )
                    SettingsField(
                        title: "备用地址（可选）",
                        placeholder: "可选",
                        text: $fallbackURL,
                        identifier: "progress-sync-fallback-url",
                        autocapitalization: .none,
                        disableAutocorrection: true
                    )
                    SettingsSecureField(
                        title: model.hasSavedProgressSyncToken ? "访问口令（已保存，留空保留）" : "访问口令（可选）",
                        placeholder: "服务端未设口令可留空",
                        text: $token,
                        identifier: "progress-sync-token"
                    )
                }

                if let error {
                    SettingsGroup {
                        SettingsNote(error, isWarning: true, identifier: "progress-sync-error")
                    }
                }

                SettingsGroup(title: "服务器操作") {
                    if !model.progressSyncConfig.isConfigured,
                       let builtInURL = model.builtInProgressSyncServerURL {
                        SettingsActionRow(
                            title: "使用内置同步服务器",
                            detail: "填入内置地址、保存并测试连接",
                            symbol: "bolt.horizontal.circle",
                            identifier: "progress-sync-quick-preset"
                        ) {
                            applyPresetAndVerify(builtInURL)
                        }
                    }
                    SettingsActionRow(
                        title: "保存配置",
                        symbol: "checkmark.circle",
                        identifier: "progress-sync-save"
                    ) {
                        saveConfiguration()
                    }
                    SettingsActionRow(
                        title: "测试连接",
                        symbol: "network",
                        identifier: "progress-sync-check",
                        enabled: !model.progressSyncChecking && !draftAddressesEmpty
                    ) {
                        Task {
                            await model.checkProgressSyncConnection(
                                draftPrimary: primaryURL,
                                draftFallback: fallbackURL,
                                draftToken: token
                            )
                        }
                    }
                    if model.canImportDeviceHistoryForHomeSync {
                        SettingsActionRow(title: "导入本机游客观看记录", identifier: "progress-sync-import-history") {
                            confirmHistoryImport = true
                        }
                    }
                    if model.hasSavedProgressSyncToken {
                        SettingsActionRow(
                            title: "清除已保存口令",
                            destructive: true,
                            identifier: "progress-sync-clear-token"
                        ) {
                            clearSavedToken()
                        }
                    }
                }
            }
        }
        .confirmationDialog("同步本机观看记录？", isPresented: $confirmHistoryImport, titleVisibility: .visible) {
            Button("导入到当前账号") { model.importDeviceHistoryForHomeSync() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("本机游客模式留下的续播位置会合并进当前账号的共享历史。")
        }
        .confirmationDialog("从 Bangumi 重新拉取全部数据？", isPresented: $confirmBangumiResync, titleVisibility: .visible) {
            Button("重新拉取") { Task { await model.resyncAllBangumiData() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会先提交待同步队列，再重新拉取 Bangumi 收藏及所有「在看」作品的分集已看状态。")
        }
        .confirmationDialog("清理失败队列项？", isPresented: $confirmDiscardFailed, titleVisibility: .visible) {
            Button("清理失败项", role: .destructive) { model.discardAllFailedSyncIntents() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅移除已被 Bangumi 返回 4xx 拒绝的挂起项。")
        }
        .alert("开启 AI API Key 服务器同步？", isPresented: $confirmEnableAIAPIKeySync) {
            Button("确认开启") {
                model.syncCategories.syncAIAPIKeys = true
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(model.aiAPIKeySyncRiskAssessment.summary)
        }
        .confirmationDialog("清除同步服务器上的 AI API Key？", isPresented: $confirmClearRemoteAIAPIKeys, titleVisibility: .visible) {
            Button("清除云端密钥", role: .destructive) {
                Task { await model.clearRemoteAIAPIKeys() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会关闭本机密钥同步并擦除同步服务器数据库中已保存的 AI API Key 记录，不会删除本机系统钥匙串中的密钥。")
        }
        .onAppear {
            enabled = model.progressSyncConfig.isEnabled
            primaryURL = model.progressSyncConfig.serverURL
            fallbackURL = model.progressSyncConfig.fallbackServerURL
        }
    }

    private var accountLabel: String {
        if let userKey = model.progressSyncUserKey {
            return "\(model.historyAccountTitle) (\(userKey))"
        }
        return "未登录 Bangumi"
    }

    private var draftAddressesEmpty: Bool {
        primaryURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && fallbackURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func saveConfiguration() {
        error = nil
        do {
            try model.saveProgressSyncConfiguration(
                enabled: enabled,
                serverURL: primaryURL,
                fallbackServerURL: fallbackURL,
                tokenInput: token
            )
            primaryURL = model.progressSyncConfig.serverURL
            fallbackURL = model.progressSyncConfig.fallbackServerURL
            token = ""
            model.showToast("进度同步配置已保存")
        } catch {
            self.error = (error as? any LocalizedError)?.errorDescription ?? "无法保存同步配置"
        }
    }

    private func applyPresetAndVerify(_ presetURL: String) {
        enabled = true
        primaryURL = presetURL
        saveConfiguration()
        guard error == nil else { return }
        Task {
            await model.checkProgressSyncConnection()
        }
    }

    private func clearSavedToken() {
        error = nil
        do {
            try model.saveProgressSyncConfiguration(
                enabled: enabled,
                serverURL: primaryURL,
                fallbackServerURL: fallbackURL,
                tokenInput: nil,
                clearToken: true
            )
            token = ""
            model.showToast("已清除同步口令")
        } catch {
            self.error = (error as? any LocalizedError)?.errorDescription ?? "无法清除同步口令"
        }
    }
}
