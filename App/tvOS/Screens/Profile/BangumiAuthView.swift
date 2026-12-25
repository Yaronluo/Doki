import SwiftUI
import UIKit
import DokiCore
import DokiUI
import DokiAppCore

/// Bangumi account entry.
///
/// The two sign-in methods are separate destinations instead of a toggle, so
/// the captcha/email form can fail or load without blocking the token form or
/// the guest entry. Signed-in users see the management page; the authorization
/// state is surfaced here rather than through a blocking launch page.
struct BangumiAuthView: View {
    @Bindable var model: AppModel
    var onboarding = false

    var body: some View {
        if let account = model.accountStatus?.bangumi, !onboarding {
            BangumiAccountManagementView(
                model: model,
                nickname: account.nickname.isEmpty ? account.username : account.nickname,
                username: account.username
            )
        } else {
            BangumiSignInChoiceView(model: model, onboarding: onboarding)
        }
    }
}

private struct BangumiSignInChoiceView: View {
    @Bindable var model: AppModel
    let onboarding: Bool

    var body: some View {
        SettingsPage(
            title: "登录 Bangumi",
            subtitle: "同步收藏与已看。",
            footnote: "也可暂不登录，本机记录照常保存。"
        ) {
            SettingsPanel {
                if model.accountSessionExpired {
                    SettingsGroup {
                        SettingsNote(
                            model.permitsAppContent
                                ? "登录已失效，可重新登录；本机记录与浏览不受影响。"
                                : "登录已失效，可重新登录或暂不登录继续使用。",
                            isWarning: true,
                            identifier: "auth-expired"
                        )
                    }
                }
                SettingsGroup(title: "登录方式") {
                    SettingsNavRow(
                        title: "邮箱登录",
                        value: "邮箱与验证码",
                        identifier: "auth-method-email",
                        route: .bangumiEmailLogin
                    )
                    SettingsNavRow(
                        title: "个人令牌",
                        value: "已有令牌",
                        identifier: "auth-method-token",
                        route: .bangumiTokenLogin
                    )
                }
                if !model.permitsAppContent {
                    SettingsGroup {
                        SettingsActionRow(
                            title: "暂不登录，继续使用",
                            identifier: "auth-skip"
                        ) {
                            model.continueWithoutBangumi()
                        }
                    }
                }
                if model.usesFixtures {
                    SettingsGroup {
                        SettingsNote("演示数据：账号与验证码不是真实 Bangumi 响应。")
                    }
                }
            }
        }
    }
}

struct BangumiEmailLoginView: View {
    @Bindable var model: AppModel
    @State private var flow: BangumiEmailLoginModel
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel) {
        self.model = model
        let loginClient = model.directLogin
        var fetchCaptcha: @Sendable () async throws -> Data = { try await loginClient.captcha() }
        var login: @Sendable (String, String, String) async throws -> String = {
            try await loginClient.login(email: $0, password: $1, captcha: $2)
        }
        #if DEBUG
        if model.usesFixtures {
            fetchCaptcha = { FixtureCaptcha.imageData() }
            login = { _, _, _ in "doki-fixture-token-000001" }
        }
        #endif
        _flow = State(initialValue: BangumiEmailLoginModel(
            fetchCaptcha: fetchCaptcha,
            login: login,
            complete: { token in try await model.importBangumiToken(token) }
        ))
    }

    var body: some View {
        SettingsPage(
            title: "邮箱登录",
            subtitle: "邮箱、密码与图片验证码。",
            footnote: "密码只用于本次登录，不会保存。"
        ) {
            SettingsPanel {
                SettingsGroup(title: "账号") {
                    SettingsField(
                        title: nil,
                        placeholder: "Bangumi 邮箱",
                        text: $flow.email,
                        identifier: "auth-email",
                        autocapitalization: .none,
                        disableAutocorrection: true
                    )
                    SettingsSecureField(
                        title: nil,
                        placeholder: "密码",
                        text: $flow.password,
                        identifier: "auth-password"
                    )
                }
                SettingsGroup(title: "验证码") {
                    captchaRow
                    SettingsField(
                        title: nil,
                        placeholder: "图片验证码",
                        text: $flow.captcha,
                        identifier: "auth-captcha",
                        autocapitalization: .none,
                        disableAutocorrection: true
                    )
                    SettingsActionRow(
                        title: captchaButtonTitle,
                        identifier: "auth-refresh-captcha",
                        enabled: !flow.isCaptchaLoading
                    ) {
                        flow.refreshCaptcha()
                    }
                }
                SettingsGroup(footer: flow.isSubmitting ? nil : flow.missingFieldHint) {
                    if flow.isSubmitting {
                        SettingsRowChrome {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text("正在连接…")
                            }
                        }
                        .accessibilityIdentifier("auth-busy")
                    }
                    if let error = flow.submitError {
                        SettingsNote(error, isWarning: true, identifier: "auth-error")
                    }
                    SettingsActionRow(
                        title: "登录",
                        identifier: "auth-login",
                        enabled: flow.canSubmit
                    ) {
                        flow.submit()
                    }
                }
            }
        }
        .onAppear { flow.loadCaptchaIfNeeded() }
        .onChange(of: flow.submitState) { _, state in
            if state == .succeeded { dismiss() }
        }
        .onDisappear {
            flow.cancel()
            Task { await model.directLogin.clear() }
        }
    }

    @ViewBuilder
    private var captchaRow: some View {
        if let data = flow.captchaData, let image = UIImage(data: data) {
            SettingsRowChrome {
                HStack(alignment: .center, spacing: 18) {
                    Image(uiImage: image)
                        .resizable()
                        .interpolation(.none)
                        .scaledToFit()
                        .frame(width: 220, height: 88)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .accessibilityLabel("Bangumi 图片验证码")
                        .accessibilityIdentifier("auth-captcha-image")
                    Text("看不清可换一张")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            }
        } else if flow.isCaptchaLoading {
            SettingsRowChrome {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("正在获取验证码…")
                        .foregroundStyle(.secondary)
                }
            }
        } else if let error = flow.captchaError {
            SettingsNote(error, isWarning: true, identifier: "auth-captcha-error")
        } else {
            SettingsNote("尚未取得验证码。")
        }
    }

    private var captchaButtonTitle: String {
        if flow.isCaptchaLoading { return "正在获取验证码…" }
        return flow.captchaData == nil ? "获取验证码" : "换一张验证码"
    }
}

struct BangumiTokenLoginView: View {
    @Bindable var model: AppModel
    @State private var flow: BangumiTokenLoginModel
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel) {
        self.model = model
        _flow = State(initialValue: BangumiTokenLoginModel(
            complete: { token in try await model.importBangumiToken(token) }
        ))
    }

    var body: some View {
        SettingsPage(
            title: "个人令牌",
            subtitle: "粘贴 Bangumi 访问令牌。",
            footnote: "令牌保存在本机钥匙串，不写入日志。"
        ) {
            SettingsPanel {
                SettingsGroup(
                    title: "令牌",
                    footer: "在 next.bgm.tv/demo/access-token 生成。"
                ) {
                    SettingsSecureField(
                        title: nil,
                        placeholder: "Bangumi 个人令牌",
                        text: $flow.token,
                        identifier: "auth-token"
                    )
                }
                SettingsGroup {
                    if flow.isSubmitting {
                        SettingsRowChrome {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text("正在验证…")
                            }
                        }
                        .accessibilityIdentifier("auth-busy")
                    }
                    if let error = flow.submitError {
                        SettingsNote(error, isWarning: true, identifier: "auth-error")
                    }
                    SettingsActionRow(
                        title: "验证并登录",
                        identifier: "auth-login",
                        enabled: flow.canSubmit
                    ) {
                        flow.submit()
                    }
                    SettingsDestinationRow(
                        title: "手机扫码推送令牌（免遥控器粘贴）",
                        value: model.webRemoteServerRunning ? "助手运行中" : "生成二维码"
                    ) {
                        LANWebRemoteSettingsView(model: model)
                    }
                }
            }
        }
        .onChange(of: flow.submitState) { _, state in
            if state == .succeeded { dismiss() }
        }
        .onChange(of: model.isBangumiSignedIn) { _, signedIn in
            if signedIn { dismiss() }
        }
        .onDisappear { flow.cancel() }
    }
}

private struct BangumiAccountManagementView: View {
    @Bindable var model: AppModel
    let nickname: String
    let username: String
    @State private var confirmLogout = false
    @State private var confirmGuestImport = false

    var body: some View {
        SettingsPage(
            title: "Bangumi 账号",
            subtitle: nickname,
            footnote: "退出只移除本机 Bangumi 授权。"
        ) {
            SettingsPanel {
                SettingsGroup(title: "账号") {
                    SettingsValueRow(title: "昵称", value: nickname)
                    SettingsValueRow(title: "用户名", value: "@\(username)")
                }
                SettingsGroup(
                    title: "同步",
                    footer: "「立即同步全部」同时同步 Bangumi 追番与 SyncServer 跨端进度和偏好。"
                ) {
                    SettingsValueRow(title: "收藏与已看", value: model.syncStatus)
                    SettingsValueRow(title: "跨端进度与偏好", value: model.crossDeviceSyncStatusSummary)
                    if let error = model.accountError {
                        SettingsNote("Bangumi 拉取失败：\(error)", isWarning: true, identifier: "auth-account-error")
                    }
                    let pendingItems = model.bangumiPendingIntentDisplays
                    if !pendingItems.isEmpty {
                        SettingsValueRow(title: "待同步队列", value: "\(pendingItems.count) 项")
                        ForEach(pendingItems.prefix(3)) { item in
                            SettingsNote(
                                "\(item.title) · \(item.detail)",
                                isWarning: item.isBlocked || model.bangumiHasSyncFailure
                            )
                        }
                    }
                    SettingsActionRow(
                        title: model.isSyncingAll ? "正在同步…" : "立即同步全部",
                        identifier: "auth-sync-now",
                        enabled: !model.isSyncingAll
                    ) {
                        Task { await model.syncAll(trigger: .manual) }
                    }
                    if model.guestBangumiImportCount > 0 {
                        SettingsActionRow(title: "导入本机收藏和已看", identifier: "auth-import-guest-marks") {
                            confirmGuestImport = true
                        }
                    }
                }
                SettingsGroup(footer: "本机记录与 TMDB / 弹弹play 配置会保留。") {
                    SettingsActionRow(
                        title: "退出账号",
                        destructive: true,
                        identifier: "auth-logout"
                    ) {
                        confirmLogout = true
                    }
                }
            }
        }
        .confirmationDialog("导入本机收藏和已看？", isPresented: $confirmGuestImport, titleVisibility: .visible) {
            Button("导入到当前 Bangumi 账号") { model.backfillLocalIntentsToBangumi() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将有对应条目和分集的本机标记加入当前账号的同步队列。")
        }
        .confirmationDialog(
            "退出这台电视的 Bangumi 账号？",
            isPresented: $confirmLogout,
            titleVisibility: .visible
        ) {
            Button("退出账号", role: .destructive) { model.logoutBangumi() }
                .accessibilityIdentifier("auth-logout-confirm")
            Button("取消", role: .cancel) {}
        } message: {
            Text("只移除 Bangumi 授权。本机播放记录、人工弹幕匹配和 TMDB / 弹弹play 配置不会改变。")
        }
    }
}

#if DEBUG
enum FixtureCaptcha {
    static func imageData() -> Data {
        let size = CGSize(width: 240, height: 96)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let text = "7392" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 48, weight: .semibold),
                .foregroundColor: UIColor.black
            ]
            text.draw(at: CGPoint(x: 52, y: 20), withAttributes: attributes)
            UIColor.black.withAlphaComponent(0.25).setStroke()
            context.cgContext.setLineWidth(2)
            for index in 0..<4 {
                let y = CGFloat(18 + index * 17)
                context.cgContext.move(to: CGPoint(x: 8, y: y))
                context.cgContext.addLine(to: CGPoint(x: 232, y: y + 9))
                context.cgContext.strokePath()
            }
        }
        return image.pngData() ?? Data()
    }
}
#endif
