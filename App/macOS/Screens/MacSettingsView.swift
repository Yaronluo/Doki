import AppKit
import Observation
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

enum MacSettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general
    case account
    case ai
    case services
    case playback
    case danmaku
    case sync
    case storage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "通用"
        case .account: "账号"
        case .ai: "看板娘"
        case .services: "服务"
        case .playback: "播放"
        case .danmaku: "弹幕"
        case .sync: "同步"
        case .storage: "存储"
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .account: "person.crop.circle"
        case .ai: "sparkles"
        case .services: "network"
        case .playback: "play.rectangle"
        case .danmaku: "text.bubble"
        case .sync: "arrow.triangle.2.circlepath"
        case .storage: "internaldrive"
        }
    }
}

/// Shared tab coordinator for the native macOS `Settings` window (`⌘,`).
/// Allows non-settings entry points (player wait overlay, menu bar, deep links)
/// to land on the exact tab before invoking `@Environment(\.openSettings)`.
@MainActor
@Observable
final class MacSettingsRouter {
    static let shared = MacSettingsRouter()
    var selectedTab: MacSettingsTab = .general

    private init() {}

    func select(_ tab: MacSettingsTab) {
        selectedTab = tab
    }

    static func tab(for route: AppRoute?) -> MacSettingsTab {
        switch route {
        case .bangumiAuth, .bangumiEmailLogin, .bangumiTokenLogin:
            return .account
        case .aiSettings:
            return .ai
        case .integrationSettings, .tmdbTokenEditor, .danmakuCredentialEditor:
            return .services
        case .sourceSettings, .sourceSubscription, .sourceDetail:
            return .playback
        case .danmakuSettings:
            return .danmaku
        case .progressSyncSettings:
            return .sync
        case .storageSettings, .diagnostics, .playbackHistory, .playbackHistoryManage, .offlinePacks:
            return .storage
        default:
            return .general
        }
    }
}

/// Native macOS toolbar-tabbed Settings window (`⌘,`):
/// strictly flat `TabView` with 7 native grouped forms and modal `.sheet` subflows —
/// never nests `NavigationStack` inside `Settings`, preventing macOS toolbar back-button
/// injection, title hijacking, and tab selection desynchronization.
struct MacSettingsView: View {
    @Bindable var model: AppModel
    @State private var router = MacSettingsRouter.shared
    @State private var localTab: MacSettingsTab
    private let usesIsolatedTabState: Bool

    init(model: AppModel, initialTab: MacSettingsTab? = nil) {
        self.model = model
        if let initialTab {
            _localTab = State(initialValue: initialTab)
            self.usesIsolatedTabState = true
        } else {
            _localTab = State(initialValue: .general)
            self.usesIsolatedTabState = false
        }
    }

    private var selectedTabBinding: Binding<MacSettingsTab> {
        if usesIsolatedTabState {
            return $localTab
        }
        return Binding(
            get: { router.selectedTab },
            set: { router.selectedTab = $0 }
        )
    }

    var body: some View {
        TabView(selection: selectedTabBinding) {
            MacGeneralSettingsTab(model: model)
                .tabItem {
                    Label(MacSettingsTab.general.title, systemImage: MacSettingsTab.general.systemImage)
                }
                .tag(MacSettingsTab.general)

            MacAccountSettingsTab(model: model)
                .tabItem {
                    Label(MacSettingsTab.account.title, systemImage: MacSettingsTab.account.systemImage)
                }
                .tag(MacSettingsTab.account)

            SharedAISettingsView(model: model, showsNavigationTitle: false)
                .tabItem {
                    Label(MacSettingsTab.ai.title, systemImage: MacSettingsTab.ai.systemImage)
                }
                .tag(MacSettingsTab.ai)

            SharedIntegrationSettingsView(model: model, showsNavigationTitle: false)
                .tabItem {
                    Label(MacSettingsTab.services.title, systemImage: MacSettingsTab.services.systemImage)
                }
                .tag(MacSettingsTab.services)

            SharedSourceSettingsView(model: model, showsNavigationTitle: false)
                .tabItem {
                    Label(MacSettingsTab.playback.title, systemImage: MacSettingsTab.playback.systemImage)
                }
                .tag(MacSettingsTab.playback)

            SharedDanmakuSettingsView(model: model, showsNavigationTitle: false)
                .tabItem {
                    Label(MacSettingsTab.danmaku.title, systemImage: MacSettingsTab.danmaku.systemImage)
                }
                .tag(MacSettingsTab.danmaku)

            SharedProgressSyncSettingsView(model: model, showsNavigationTitle: false)
                .tabItem {
                    Label(MacSettingsTab.sync.title, systemImage: MacSettingsTab.sync.systemImage)
                }
                .tag(MacSettingsTab.sync)

            MacStorageSettingsTab(model: model)
                .tabItem {
                    Label(MacSettingsTab.storage.title, systemImage: MacSettingsTab.storage.systemImage)
                }
                .tag(MacSettingsTab.storage)
        }
        .accessibilityIdentifier("settings-root")
    }
}

// MARK: - General Tab (Appearance, Menu Bar & About)

private struct MacGeneralSettingsTab: View {
    private enum GeneralSheet: String, Identifiable {
        case about
        case licenses
        var id: String { rawValue }
    }

    @Bindable var model: AppModel
    @State private var menuBarVisibility = MacMenuBarVisibilityStore.shared
    @State private var activeSheet: GeneralSheet?

    var body: some View {
        Form {
            Section("外观") {
                Picker("外观模式", selection: $model.appearanceMode) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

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

            Section {
                Toggle("在菜单栏显示 Doki 快捷助手", isOn: menuBarVisibility.binding)
            } header: {
                Text("菜单栏")
            } footer: {
                Text("可在屏幕顶部快速继续观看、查看追更排期、一键同步或直达我的追番。")
            }

            Section("关于 Doki") {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Doki for Mac")
                            .font(.headline)
                        Text("版本 \(model.appVersion) · Apple Silicon 原生客户端")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("详情与署名") {
                        activeSheet = .about
                    }
                    .controlSize(.small)
                    .accessibilityIdentifier("settings-about")
                }
                .padding(.vertical, 4)

                LabeledContent("开源许可与 NOTICE") {
                    Button("查看") {
                        activeSheet = .licenses
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $activeSheet) { sheet in
            NavigationStack {
                Group {
                    switch sheet {
                    case .about:
                        MacAboutView(model: model)
                            .sharedBrowseDestinations(model: model)
                    case .licenses:
                        SharedLicensesView()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { activeSheet = nil }
                    }
                }
            }
            .frame(minWidth: 500, idealWidth: 560, minHeight: 420, idealHeight: 520)
        }
    }
}

// MARK: - Account Tab (Inline Bangumi Account & Modal Sign-In)

private struct MacAccountSettingsTab: View {
    private enum AuthSheet: String, Identifiable {
        case email
        case token
        var id: String { rawValue }
    }

    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL
    @State private var authSheet: AuthSheet?
    @State private var confirmGuestImport = false
    @State private var confirmSignOut = false
    @State private var pendingQueueExpanded = false

    private var signOutMessage: String {
        let pending = model.bangumiPendingSyncCount
        if pending > 0 {
            return "还有 \(pending) 项未同步。退出后仍保留在本机，重新登录后可继续同步；播放记录、离线包不受影响。"
        }
        return "退出后以游客继续使用；播放记录和离线包保留在本机，Bangumi 收藏不再显示账号状态。"
    }

    var body: some View {
        Form {
            if let account = model.accountStatus?.bangumi {
                let displayName = account.nickname.isEmpty ? account.username : account.nickname
                let pendingCount = model.bangumiPendingSyncCount
                let hasIssue = pendingCount > 0 || model.bangumiHasAnySyncIssue

                Section("Bangumi 账号") {
                    HStack(spacing: 12) {
                        accountAvatar(displayName: displayName)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(displayName)
                                .font(.headline)
                                .lineLimit(1)
                            Text("@\(account.username)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        if let webURL = URL(string: "https://bgm.tv/user/\(account.username)") {
                            Button("打开主页") {
                                openURL(webURL)
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 2)
                    .accessibilityIdentifier("settings-bangumi")

                    LabeledContent("同步状态") {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(hasIssue ? Color.orange : MacDesignTokens.live(for: scheme))
                                .frame(width: 7, height: 7)
                            Text(model.syncStatus)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let accountError = model.accountError {
                        Label("Bangumi 拉取失败：\(accountError)", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("auth-account-error")
                    }

                    LabeledContent("跨端进度与偏好", value: model.crossDeviceSyncStatusSummary)

                    let pendingItems = model.bangumiPendingIntentDisplays
                    if pendingItems.isEmpty {
                        LabeledContent("待同步队列", value: "0 项")
                    } else {
                        SettingsAdvancedDisclosure(
                            title: "待同步队列",
                            badge: "\(pendingCount) 项",
                            isExpanded: $pendingQueueExpanded,
                            accessibilityID: "settings-pending-sync-queue"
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
                                    .controlSize(.small)
                                }
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        if model.guestBangumiImportCount > 0 {
                            Button("导入 \(model.guestBangumiImportCount) 条游客记录") {
                                confirmGuestImport = true
                            }
                        }
                        Spacer()
                        Button {
                            Task { await model.syncAll(trigger: .manual) }
                        } label: {
                            HStack(spacing: 6) {
                                if model.isSyncingAll {
                                    ProgressView().controlSize(.small)
                                }
                                Text(model.isSyncingAll ? "同步中…" : "立即同步全部")
                            }
                        }
                        .disabled(model.isSyncingAll)

                        Button("退出登录", role: .destructive) {
                            confirmSignOut = true
                        }
                        .accessibilityIdentifier("auth-sign-out")
                    }
                }
            } else {
                if model.accountSessionExpired {
                    Section {
                        Label(
                            "登录已失效，可重新登录；本机记录与浏览不受影响。",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .foregroundStyle(.orange)
                        .font(.footnote)
                        .accessibilityIdentifier("auth-expired")
                    }
                }

                Section {
                    HStack(spacing: 12) {
                        accountAvatar(displayName: model.profileDisplayName)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("未登录 Bangumi")
                                .font(.headline)
                            Text("当前为游客模式，本机播放记录与追番仍会保留。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .accessibilityIdentifier("settings-bangumi")

                    LabeledContent("邮箱密码登录") {
                        Button("登录…") {
                            authSheet = .email
                        }
                        .controlSize(.small)
                        .accessibilityIdentifier("auth-method-email")
                    }

                    LabeledContent("个人令牌登录") {
                        Button("输入令牌…") {
                            authSheet = .token
                        }
                        .controlSize(.small)
                        .accessibilityIdentifier("auth-method-token")
                    }
                } header: {
                    Text("Bangumi 账号")
                } footer: {
                    Text("连接 Bangumi 账号后，可在 Mac、iPhone 与 Apple TV 之间同步追番状态、分集已看与评分短评。")
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $authSheet) { sheet in
            NavigationStack {
                Group {
                    switch sheet {
                    case .email:
                        SharedBangumiEmailLoginView(model: model)
                    case .token:
                        SharedBangumiTokenLoginView(model: model)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { authSheet = nil }
                    }
                }
            }
            .frame(minWidth: 420, idealWidth: 460, minHeight: 320, idealHeight: 400)
        }
        .confirmationDialog("退出登录？", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("退出并以游客继续", role: .destructive) {
                model.logoutBangumi(continueAsGuest: true)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(signOutMessage)
        }
        .confirmationDialog("导入本机收藏和已看？", isPresented: $confirmGuestImport, titleVisibility: .visible) {
            Button("导入到当前 Bangumi 账号") { model.backfillLocalIntentsToBangumi() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将有对应条目和分集的本机标记加入当前账号的同步队列。")
        }
    }

    @ViewBuilder
    private func accountAvatar(displayName: String) -> some View {
        if let avatarURL = model.profileAvatarURL {
            DokiArtworkView(
                assetName: nil,
                title: displayName,
                accentHex: "2C2D36",
                remoteURL: avatarURL,
                retainWhileLoading: true,
                pixelLimit: 120
            )
            .frame(width: 40, height: 40)
            .clipShape(Circle())
        } else {
            ZStack {
                Circle().fill(Color.secondary.opacity(0.14))
                Image(systemName: model.isBangumiSignedIn ? "person.fill" : "person")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 40, height: 40)
        }
    }
}

// MARK: - Storage, Cache, Backup & Diagnostics Tab

private struct MacStorageSettingsTab: View {
    @Bindable var model: AppModel

    var body: some View {
        SharedBackupDiagnosticsView(
            model: model,
            showsNavigationTitle: false,
            onOpenPlaybackHistory: {
                openInMainWindow(route: .playbackHistory)
            },
            onOpenOfflinePacks: {
                openInMainWindow(route: .offlinePacks)
            }
        )
    }

    private func openInMainWindow(route: AppRoute) {
        model.selectedTab = .profile
        model.profilePath = [route]
        if let mainWindow = NSApp.windows.first(where: { $0.canBecomeMain && !($0.title.contains("设置") || $0.title.contains("Settings")) }) {
            mainWindow.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}
