import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Native Form-based Bangumi onboarding for iPhone / Mac (not tvOS SettingsPanel).
struct SharedBangumiAuthView: View {
    @Bindable var model: AppModel
    var onboarding = false
    @State private var confirmGuestImport = false
    @State private var confirmSignOut = false
    @State private var pendingQueueExpanded = false

    private var signOutMessage: String {
        let pending = model.bangumiPendingSyncCount
        if pending > 0 {
            return "还有 \(pending) 项未同步。退出后仍保留在本机，重新登录后可继续同步；播放记录、离线包和开播提醒不受影响。"
        }
        return "退出后以游客继续使用；播放记录、离线包和开播提醒保留在本机，Bangumi 收藏不再显示账号状态。"
    }

    var body: some View {
        if let account = model.accountStatus?.bangumi, !onboarding {
            Form {
                Section("Bangumi 账号") {
                    LabeledContent("昵称", value: account.nickname.isEmpty ? account.username : account.nickname)
                    LabeledContent("用户名", value: account.username)
                }
                Section("同步") {
                    LabeledContent("收藏与已看", value: model.syncStatus)
                    if let accountError = model.accountError {
                        Label("Bangumi 拉取失败：\(accountError)", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("auth-account-error")
                    }
                    LabeledContent("跨端进度与偏好", value: model.crossDeviceSyncStatusSummary)
                    let pendingItems = model.bangumiPendingIntentDisplays
                    if !pendingItems.isEmpty {
                        SettingsAdvancedDisclosure(
                            title: "待同步队列",
                            badge: "\(pendingItems.count) 项",
                            isExpanded: $pendingQueueExpanded,
                            accessibilityID: "auth-pending-sync-queue"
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
                    Button(model.isSyncingAll ? "正在同步…" : "立即同步全部") {
                        Task { await model.syncAll(trigger: .manual) }
                    }
                    .disabled(model.isSyncingAll)
                    if model.guestBangumiImportCount > 0 {
                        Button("导入本机收藏和已看") { confirmGuestImport = true }
                    }
                }
                Section {
                    Button("退出登录", role: .destructive) {
                        confirmSignOut = true
                    }
                    .accessibilityIdentifier("auth-sign-out")
                }
            }
            .navigationTitle("账号")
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
        } else {
            SharedBangumiSignInChoiceView(model: model, onboarding: onboarding)
        }
    }
}

private struct SharedBangumiSignInChoiceView: View {
    @Bindable var model: AppModel
    let onboarding: Bool

    var body: some View {
        Form {
            if model.accountSessionExpired {
                Section {
                    Text(model.permitsAppContent
                         ? "登录已失效，可重新登录；本机记录与浏览不受影响。"
                         : "登录已失效，可重新登录或暂不登录继续使用。")
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("auth-expired")
                }
            }
            Section("登录方式") {
                NavigationLink(value: AppRoute.bangumiEmailLogin) {
                    Label("邮箱登录", systemImage: "envelope")
                }
                .accessibilityIdentifier("auth-method-email")
                NavigationLink(value: AppRoute.bangumiTokenLogin) {
                    Label("个人令牌", systemImage: "key")
                }
                .accessibilityIdentifier("auth-method-token")
            }
            if !model.permitsAppContent {
                Section {
                    Button("暂不登录，继续使用") {
                        model.continueWithoutBangumi()
                    }
                    .accessibilityIdentifier("auth-skip")
                } footer: {
                    Text("游客可浏览热播并保存本机记录；登录后可同步收藏与已看。")
                }
            }
        }
        .navigationTitle("登录 Bangumi")
        .navigationDestination(for: AppRoute.self) { route in
            switch route {
            case .bangumiEmailLogin:
                SharedBangumiEmailLoginView(model: model)
            case .bangumiTokenLogin:
                SharedBangumiTokenLoginView(model: model)
            default:
                EmptyView()
            }
        }
    }
}

struct SharedBangumiEmailLoginView: View {
    @Bindable var model: AppModel
    @State private var flow: BangumiEmailLoginModel
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel) {
        self.model = model
        let loginClient = model.directLogin
        _flow = State(initialValue: BangumiEmailLoginModel(
            fetchCaptcha: { try await loginClient.captcha() },
            login: { try await loginClient.login(email: $0, password: $1, captcha: $2) },
            complete: { token in try await model.importBangumiToken(token) }
        ))
    }

    var body: some View {
        Form {
            Section("账号") {
                TextField("Bangumi 邮箱", text: $flow.email)
                    .textContentType(.emailAddress)
                    .accessibilityIdentifier("auth-email")
                    #if os(iOS)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
                SecureField("密码", text: $flow.password)
                    .textContentType(.password)
                    .accessibilityIdentifier("auth-password")
            }
            Section("验证码") {
                if let data = flow.captchaData, let image = PlatformImage(data: data) {
                    Image(platformImage: image)
                        .resizable()
                        .interpolation(.none)
                        .scaledToFit()
                        .frame(height: 56)
                        .accessibilityIdentifier("auth-captcha-image")
                } else if flow.isCaptchaLoading {
                    ProgressView("正在获取验证码…")
                } else if let error = flow.captchaError {
                    Text(error).foregroundStyle(.orange)
                }
                TextField("图片验证码", text: $flow.captcha)
                    .accessibilityIdentifier("auth-captcha")
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
                Button("换一张") { flow.refreshCaptcha() }
                    .disabled(flow.isCaptchaLoading)
                    .accessibilityIdentifier("auth-refresh-captcha")
            }
            if let error = flow.submitError {
                Section {
                    Text(error).foregroundStyle(.red)
                        .accessibilityIdentifier("auth-error")
                }
            }
            Section {
                Button(flow.isSubmitting ? "正在连接…" : "登录") {
                    flow.submit()
                }
                .disabled(!flow.canSubmit)
                .accessibilityIdentifier("auth-login")
            } footer: {
                if let hint = flow.missingFieldHint, !flow.isSubmitting {
                    Text(hint)
                }
            }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("邮箱登录")
        .onAppear { flow.loadCaptchaIfNeeded() }
        .onChange(of: flow.submitState) { _, state in
            if state == .succeeded { dismiss() }
        }
        .onDisappear {
            flow.cancel()
            Task { await model.directLogin.clear() }
        }
    }
}

struct SharedBangumiTokenLoginView: View {
    @Bindable var model: AppModel
    @State private var token = ""
    @State private var busy = false
    @State private var errorMessage: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                SecureField("个人令牌", text: $token)
                    .accessibilityIdentifier("auth-token-field")
            } footer: {
                Text("在 Bangumi 网页的「个人令牌」页面生成后粘贴。密码不会保存。")
            }
            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
            Section {
                Button(busy ? "保存中…" : "保存并继续") {
                    Task { await submit() }
                }
                .disabled(busy || token.trimmingCharacters(in: .whitespacesAndNewlines).count < 16)
                .accessibilityIdentifier("auth-token-submit")
            }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("个人令牌")
    }

    private func submit() async {
        busy = true
        defer { busy = false }
        do {
            try await model.importBangumiToken(token)
            dismiss()
        } catch {
            errorMessage = (error as? any LocalizedError)?.errorDescription ?? "令牌无效"
        }
    }
}
