import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Dedicated macOS Bangumi Account & Sign-In screen (Plan A · Apple Account style):
/// - Seamless native macOS canvas (eliminates the clipped top gradient band)
/// - Centered profile header with compact status pill & native window toolbar actions
/// - Standalone amber alert banner with inline Retry / Route Settings on fetch or auth issues
/// - Collection overview card with proportional breakdown bar and interactive hover tiles
/// - Deduplicated System-Settings-style Sync Services card & native destructive sign-out card
struct MacAccountView: View {
    @Bindable var model: AppModel
    var onboarding: Bool = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @Environment(\.openSettings) private var openSettings

    @State private var isSyncing = false
    @State private var pendingQueueExpanded = false
    @State private var confirmGuestImport = false
    @State private var confirmSignOut = false

    private static let contentMaxWidth: CGFloat = 660

    private var effectiveSyncing: Bool {
        isSyncing || model.isSyncingAll
    }

    private var signOutMessage: String {
        let pending = model.bangumiPendingSyncCount
        if pending > 0 {
            return "还有 \(pending) 项未同步。退出后仍保留在本机，重新登录后可继续同步；播放记录、离线包和开播提醒不受影响。"
        }
        return "退出后以游客继续使用；播放记录、离线包和开播提醒保留在本机，Bangumi 收藏不再显示账号状态。"
    }

    var body: some View {
        Group {
            if let account = model.accountStatus?.bangumi, !onboarding {
                signedInView(account: account)
            } else {
                signedOutView
            }
        }
        .accessibilityIdentifier(onboarding ? "auth-onboarding-mac" : "mac-account-root")
    }

    // MARK: - Signed-In Native Grouped Account Page

    private func signedInView(account: BangumiAccount) -> some View {
        let displayName = account.nickname.isEmpty ? account.username : account.nickname
        let profileWebURL = URL(string: "https://bgm.tv/user/\(account.username)")
        let pendingCount = model.bangumiPendingSyncCount
        let pendingItems = model.bangumiPendingIntentDisplays
        let hasIssue = pendingCount > 0 || model.bangumiHasAnySyncIssue || model.accountSessionExpired

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // 1. Centered Apple-Account-Style Identity Header
                identityHeader(
                    account: account,
                    displayName: displayName,
                    pendingCount: pendingCount,
                    hasIssue: hasIssue
                )

                // 2. Standalone Issue Banner (only when error or session expired)
                if model.accountSessionExpired {
                    issueBanner(
                        title: "Bangumi 授权已失效",
                        detail: "请重新登录以恢复收藏与分集已看写回；本机播放记录与浏览不受影响。",
                        primaryTitle: "前往账号设置",
                        primaryAction: { openSettingsTab(.account) },
                        secondaryTitle: nil,
                        secondaryAction: nil,
                        accessibilityID: "auth-expired"
                    )
                } else if let accountError = model.accountError {
                    issueBanner(
                        title: "Bangumi 数据拉取失败",
                        detail: accountError,
                        primaryTitle: effectiveSyncing ? "重试中…" : "重试",
                        primaryDisabled: effectiveSyncing,
                        primaryAction: { Task { await syncNow() } },
                        secondaryTitle: "线路设置",
                        secondaryAction: { openSettingsTab(.services) },
                        accessibilityID: "auth-account-error"
                    )
                }

                // 3. Collection Overview Card (Proportional Bar + Interactive Tiles)
                collectionOverviewCard

                // 4. Deduplicated Sync Services Card (System Settings Icon Rows)
                syncServicesSection(
                    pendingCount: pendingCount,
                    pendingItems: pendingItems
                )

                // 5. Native Grouped Destructive Sign-Out Card + Footnote
                signOutSection(pendingCount: pendingCount)
            }
            .frame(maxWidth: Self.contentMaxWidth, alignment: .leading)
            .padding(.horizontal, MacDesignTokens.horizontalInset)
            .padding(.top, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .background(MacDesignTokens.canvas(for: scheme, pureBlack: pureBlack).ignoresSafeArea())
        .macPageChrome(.standard(title: "Bangumi 账号"))
        .toolbar {
            ToolbarSpacer(.flexible)
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await syncNow() }
                } label: {
                    HStack(spacing: 6) {
                        if effectiveSyncing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text(effectiveSyncing ? "同步中…" : "立即同步")
                    }
                }
                .disabled(effectiveSyncing)
                .help("立即同步 Bangumi 收藏、分集已看与跨端进度")
                .accessibilityIdentifier("account-sync-now")

                if let profileWebURL {
                    Button {
                        openURL(profileWebURL)
                    } label: {
                        Label("打开主页", systemImage: "arrow.up.right.square")
                    }
                    .help("在浏览器打开 bgm.tv 个人主页")
                    .accessibilityIdentifier("account-open-bangumi-web")
                }
            }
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

    // MARK: - 1. Centered Identity Header

    private func identityHeader(
        account: BangumiAccount,
        displayName: String,
        pendingCount: Int,
        hasIssue: Bool
    ) -> some View {
        let statusColor: Color = hasIssue ? .orange : MacDesignTokens.live(for: scheme)
        let pillText: String = {
            if model.accountSessionExpired {
                return "授权已失效"
            }
            if model.bangumiHasSyncFailure {
                return pendingCount > 0 ? "同步失败 · \(pendingCount) 项" : "同步异常"
            }
            if model.accountError != nil {
                return "拉取异常"
            }
            if pendingCount > 0 {
                return "\(pendingCount) 项待同步"
            }
            return model.syncStatus.isEmpty ? "已同步" : "已同步 · \(model.syncStatus)"
        }()

        return VStack(spacing: 10) {
            accountAvatar(size: 76, displayName: displayName)
                .shadow(
                    color: .black.opacity(scheme == .dark ? 0.42 : 0.10),
                    radius: 14,
                    y: 5
                )

            VStack(spacing: 4) {
                Text(displayName)
                    .font(.system(size: 24, weight: .bold))
                    .tracking(-0.35)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Text("@\(account.username)")
                    Text("·")
                    Text("Bangumi")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)
                Text(pillText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(hasIssue ? Color.orange : .secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                hasIssue
                    ? Color.orange.opacity(scheme == .dark ? 0.16 : 0.10)
                    : cardFill,
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(
                    hasIssue
                        ? Color.orange.opacity(scheme == .dark ? 0.34 : 0.26)
                        : cardStroke,
                    lineWidth: 0.75
                )
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
        .padding(.bottom, 4)
    }

    // MARK: - 2. Standalone Issue Banner

    private func issueBanner(
        title: String,
        detail: String,
        primaryTitle: String,
        primaryDisabled: Bool = false,
        primaryAction: @escaping () -> Void,
        secondaryTitle: String?,
        secondaryAction: (() -> Void)?,
        accessibilityID: String
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 28, height: 28)
                .background(
                    Color.orange.opacity(scheme == .dark ? 0.20 : 0.14),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 10)

            HStack(spacing: 6) {
                if let secondaryTitle, let secondaryAction {
                    Button(secondaryTitle, action: secondaryAction)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                Button(primaryTitle, action: primaryAction)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(primaryDisabled)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            Color.orange.opacity(scheme == .dark ? 0.13 : 0.08),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    Color.orange.opacity(scheme == .dark ? 0.32 : 0.24),
                    lineWidth: 0.75
                )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(accessibilityID)
    }

    // MARK: - 3. Collection Overview Card

    private struct AccountStatEntry: Identifiable {
        let id: String
        let title: String
        let count: Int
        let dotColor: Color
        let filter: LibraryFilter?
    }

    private var collectionOverviewCard: some View {
        let watching = model.libraryCounts[.watching] ?? 0
        let completed = model.libraryCounts[.completed] ?? 0
        let planned = model.libraryCounts[.planned] ?? 0
        let paused = model.libraryCounts[.paused] ?? 0
        let dropped = model.libraryCounts[.dropped] ?? 0
        let history = model.profileLocalHistoryCount
        let totalTracked = watching + completed + planned + paused + dropped

        let watchingColor = MacDesignTokens.accent(for: scheme)
        let completedColor = MacDesignTokens.live(for: scheme)
        let plannedColor = Color.blue
        let pausedColor = Color.orange
        let droppedColor = Color.red
        let historyColor = Color.secondary

        let segments: [(id: String, count: Int, color: Color)] = [
            ("watching", watching, watchingColor),
            ("completed", completed, completedColor),
            ("planned", planned, plannedColor),
            ("paused", paused, pausedColor),
            ("dropped", dropped, droppedColor)
        ].filter { $0.count > 0 }

        let entries: [AccountStatEntry] = [
            AccountStatEntry(id: "watching", title: "在看", count: watching, dotColor: watchingColor, filter: .watching),
            AccountStatEntry(id: "completed", title: "已看", count: completed, dotColor: completedColor, filter: .completed),
            AccountStatEntry(id: "planned", title: "想看", count: planned, dotColor: plannedColor, filter: .planned),
            AccountStatEntry(id: "paused", title: "搁置", count: paused, dotColor: pausedColor, filter: .paused),
            AccountStatEntry(id: "dropped", title: "抛弃", count: dropped, dotColor: droppedColor, filter: .dropped),
            AccountStatEntry(id: "history", title: "本机历史", count: history, dotColor: historyColor, filter: nil)
        ]

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("追番概览")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text(totalTracked > 0 ? "共收藏 \(totalTracked) 部" : "暂无收藏记录")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            // Proportional breakdown bar
            GeometryReader { proxy in
                let totalWidth = max(proxy.size.width, 1)
                let gap: CGFloat = 2
                if totalTracked > 0 && !segments.isEmpty {
                    let available = max(totalWidth - gap * CGFloat(max(segments.count - 1, 0)), 1)
                    HStack(spacing: gap) {
                        ForEach(segments, id: \.id) { segment in
                            let ratio = CGFloat(segment.count) / CGFloat(totalTracked)
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .fill(segment.color)
                                .frame(width: max(4, available * ratio))
                        }
                    }
                } else {
                    Capsule()
                        .fill(Color.primary.opacity(scheme == .dark ? 0.10 : 0.07))
                }
            }
            .frame(height: 7)
            .clipShape(Capsule())
            .accessibilityHidden(true)

            // Interactive stat tiles
            HStack(spacing: 6) {
                ForEach(entries) { entry in
                    MacAccountStatTile(
                        title: entry.title,
                        count: entry.count,
                        dotColor: entry.dotColor
                    ) {
                        if let filter = entry.filter {
                            model.libraryFilter = filter
                            model.selectedTab = .profile
                            model.profilePath = []
                        } else {
                            model.selectedTab = .profile
                            model.profilePath = [.playbackHistory]
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(cardFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 0.75)
        }
        .shadow(
            color: .black.opacity(scheme == .dark ? 0.0 : 0.035),
            radius: 6,
            y: 2
        )
    }

    // MARK: - 4. Sync Services Card

    private func syncServicesSection(
        pendingCount: Int,
        pendingItems: [BangumiPendingIntentDisplay]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("同步服务")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 12)

            VStack(spacing: 0) {
                // Row 1: Bangumi Collection & Watched Sync
                serviceRow(
                    icon: "bookmark.fill",
                    iconColor: MacDesignTokens.accent(for: scheme),
                    title: "Bangumi 收藏与已看",
                    subtitle: model.syncStatus
                ) {
                    HStack(spacing: 8) {
                        if !model.bangumiRouteLabel.isEmpty {
                            Text(model.bangumiRouteLabel)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Button("线路") {
                            openSettingsTab(.services)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("打开 Bangumi 线路与服务设置")
                    }
                }

                cardDivider

                // Row 2: Cross-Device Progress & Preferences (SyncServer)
                serviceRow(
                    icon: "arrow.triangle.2.circlepath",
                    iconColor: .blue,
                    title: "跨端进度与偏好",
                    subtitle: model.crossDeviceSyncStatusSummary
                ) {
                    Button("设置") {
                        openSettingsTab(.sync)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("打开跨端进度与偏好同步设置")
                }

                cardDivider

                // Row 3: Pending Write-Back Queue
                if pendingItems.isEmpty {
                    serviceRow(
                        icon: "tray.fill",
                        iconColor: Color.secondary.opacity(0.75),
                        title: "待同步队列",
                        subtitle: "全部变更已写回 Bangumi"
                    ) {
                        Text("0 项")
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                } else {
                    VStack(spacing: 0) {
                        Button {
                            if reduceMotion {
                                pendingQueueExpanded.toggle()
                            } else {
                                withAnimation(MacMotion.snappy) {
                                    pendingQueueExpanded.toggle()
                                }
                            }
                        } label: {
                            HStack(spacing: 12) {
                                iconBadge(systemName: "tray.full.fill", color: .orange)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("待同步队列")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text("点击查看未写回的番剧与分集明细")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 12)
                                Text("\(pendingCount) 项")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        Color.orange.opacity(scheme == .dark ? 0.18 : 0.12),
                                        in: Capsule()
                                    )
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                                    .rotationEffect(.degrees(pendingQueueExpanded ? 90 : 0))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("account-pending-sync-queue")

                        if pendingQueueExpanded {
                            VStack(spacing: 0) {
                                ForEach(Array(pendingItems.enumerated()), id: \.element.id) { index, item in
                                    if index > 0 {
                                        Divider()
                                            .opacity(0.35)
                                            .padding(.leading, 54)
                                    }
                                    HStack(alignment: .center, spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title)
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(.primary)
                                            Text(item.detail)
                                                .font(.caption2)
                                                .foregroundStyle(item.isBlocked ? .orange : .secondary)
                                        }
                                        Spacer(minLength: 8)
                                        Button("移除", role: .destructive) {
                                            model.discardSyncIntent(id: item.id)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                    .padding(.leading, 54)
                                    .padding(.trailing, 14)
                                    .padding(.vertical, 9)
                                }
                            }
                            .padding(.bottom, 4)
                            .background(Color.primary.opacity(scheme == .dark ? 0.03 : 0.02))
                        }
                    }
                }

                // Row 4 (Conditional): Import Guest Records
                if model.guestBangumiImportCount > 0 {
                    cardDivider
                    serviceRow(
                        icon: "square.and.arrow.down.on.square.fill",
                        iconColor: .teal,
                        title: "导入本机收藏与已看",
                        subtitle: "检测到 \(model.guestBangumiImportCount) 条游客标记可合并至当前账号"
                    ) {
                        Button("导入") {
                            confirmGuestImport = true
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }
            .background(cardFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(cardStroke, lineWidth: 0.75)
            }
            .shadow(
                color: .black.opacity(scheme == .dark ? 0.0 : 0.035),
                radius: 6,
                y: 2
            )
        }
    }

    // MARK: - 5. Native Grouped Destructive Sign-Out Section

    private func signOutSection(pendingCount: Int) -> some View {
        VStack(spacing: 8) {
            MacAccountDestructiveRowButton(
                title: "退出登录",
                cardFill: cardFill,
                cardStroke: cardStroke
            ) {
                confirmSignOut = true
            }
            .accessibilityIdentifier("auth-sign-out")

            Text(
                pendingCount > 0
                    ? "当前有 \(pendingCount) 项待同步变更，退出后仍会保留在本机。"
                    : "退出后以游客继续使用，本机播放记录与离线缓存仍会保留。"
            )
            .font(.caption)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Shared Card Building Blocks

    private var cardFill: Color {
        if scheme == .dark {
            return reduceTransparency
                ? Color(red: 0.115, green: 0.120, blue: 0.138)
                : Color.white.opacity(0.055)
        }
        return reduceTransparency ? .white : Color.white.opacity(0.96)
    }

    private var cardStroke: Color {
        MacDesignTokens.hairline(for: scheme)
    }

    private var cardDivider: some View {
        Divider()
            .opacity(scheme == .dark ? 0.35 : 0.50)
            .padding(.leading, 54)
    }

    private func iconBadge(systemName: String, color: Color) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func serviceRow<Trailing: View>(
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 12) {
            iconBadge(systemName: icon, color: iconColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func accountAvatar(size: CGFloat, displayName: String) -> some View {
        if let avatarURL = model.profileAvatarURL {
            DokiArtworkView(
                assetName: nil,
                title: displayName,
                accentHex: "2C2D36",
                remoteURL: avatarURL,
                retainWhileLoading: true,
                pixelLimit: 320
            )
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay {
                Circle().strokeBorder(
                    scheme == .dark ? Color.white.opacity(0.20) : Color.black.opacity(0.08),
                    lineWidth: 1
                )
            }
        } else {
            ZStack {
                Circle()
                    .fill(cardFill)
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(width: size, height: size)
            .overlay {
                Circle().strokeBorder(cardStroke, lineWidth: 1)
            }
        }
    }

    private func openSettingsTab(_ tab: MacSettingsTab) {
        MacSettingsRouter.shared.select(tab)
        openSettings()
    }

    private func syncNow() async {
        isSyncing = true
        defer { isSyncing = false }
        await model.syncAll(trigger: .manual)
    }

    // MARK: - Signed-Out / Onboarding Card View

    private var signedOutView: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(MacDesignTokens.accent(for: scheme).gradient)
                            .frame(width: 64, height: 64)
                        Image(systemName: "sparkles.tv.fill")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .shadow(color: .black.opacity(scheme == .dark ? 0.36 : 0.14), radius: 14, y: 6)

                    Text("登录 Bangumi")
                        .font(.system(size: 24, weight: .bold))
                        .tracking(-0.35)

                    Text("连接你的 Bangumi 番剧计划，在 Mac、iPhone 与 Apple TV 之间同步追番、分集已看与评分短评。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                }
                .padding(.top, 16)

                if model.accountSessionExpired {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(model.permitsAppContent
                             ? "登录已失效，可重新登录；本机记录与浏览不受影响。"
                             : "登录已失效，可重新登录或暂不登录继续使用。")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    .padding(14)
                    .background(
                        Color.orange.opacity(scheme == .dark ? 0.14 : 0.09),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.30), lineWidth: 0.75)
                    }
                    .accessibilityIdentifier("auth-expired")
                }

                VStack(spacing: 0) {
                    signInOptionRow(
                        route: .bangumiEmailLogin,
                        title: "邮箱密码登录",
                        subtitle: "使用 Bangumi 账号邮箱与验证码快速授权",
                        systemImage: "envelope.fill",
                        iconColor: .blue,
                        identifier: "auth-method-email"
                    )

                    Divider()
                        .opacity(scheme == .dark ? 0.35 : 0.50)
                        .padding(.leading, 64)

                    signInOptionRow(
                        route: .bangumiTokenLogin,
                        title: "个人令牌登录",
                        subtitle: "在 bgm.tv 生成 Access Token 后粘贴，本地不保存密码",
                        systemImage: "key.fill",
                        iconColor: MacDesignTokens.accent(for: scheme),
                        identifier: "auth-method-token"
                    )
                }
                .background(cardFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(cardStroke, lineWidth: 0.75)
                }
                .shadow(
                    color: .black.opacity(scheme == .dark ? 0.0 : 0.035),
                    radius: 6,
                    y: 2
                )

                if !model.permitsAppContent {
                    VStack(spacing: 8) {
                        Button("暂不登录，以游客继续") {
                            model.continueWithoutBangumi()
                        }
                        .buttonStyle(MacGlassPillButtonStyle(height: 36, horizontalPadding: 20))
                        .accessibilityIdentifier("auth-skip")

                        Text("游客模式可浏览热播、番剧库并保存本机播放历史；随时可在「我的」页登录。")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: 500)
            .padding(.horizontal, MacDesignTokens.horizontalInset)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity)
        }
        .background(MacDesignTokens.canvas(for: scheme, pureBlack: pureBlack).ignoresSafeArea())
        .macPageChrome(.standard(title: "登录 Bangumi"))
        .navigationDestination(for: AppRoute.self) { route in
            switch route {
            case .bangumiEmailLogin:
                SharedBangumiEmailLoginView(model: model)
                    .macSecondaryFormChrome(title: "邮箱登录")
            case .bangumiTokenLogin:
                SharedBangumiTokenLoginView(model: model)
                    .macSecondaryFormChrome(title: "个人令牌")
            default:
                EmptyView()
            }
        }
    }

    private func signInOptionRow(
        route: AppRoute,
        title: String,
        subtitle: String,
        systemImage: String,
        iconColor: Color,
        identifier: String
    ) -> some View {
        NavigationLink(value: route) {
            MacAccountSignInOptionLabel(
                title: title,
                subtitle: subtitle,
                systemImage: systemImage,
                iconColor: iconColor
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - Interactive Stat Tile

private struct MacAccountStatTile: View {
    let title: String
    let count: Int
    let dotColor: Color
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Text("\(count)")
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(hovering ? .primary : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .background(
                hovering
                    ? Color.primary.opacity(scheme == .dark ? 0.08 : 0.045)
                    : Color.primary.opacity(scheme == .dark ? 0.03 : 0.02),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        hovering ? MacDesignTokens.hairline(for: scheme, hovering: true) : .clear,
                        lineWidth: 0.75
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.97))
        .onHover { inside in
            if reduceMotion {
                hovering = inside
            } else {
                withAnimation(MacMotion.micro) {
                    hovering = inside
                }
            }
        }
        .help("查看「\(title)」")
    }
}

// MARK: - Native Destructive Grouped Row Button

private struct MacAccountDestructiveRowButton: View {
    let title: String
    let cardFill: Color
    let cardStroke: Color
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(role: .destructive, action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background(
                    hovering
                        ? Color.red.opacity(scheme == .dark ? 0.14 : 0.06)
                        : cardFill,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            hovering ? Color.red.opacity(0.28) : cardStroke,
                            lineWidth: 0.75
                        )
                }
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.99))
        .onHover { inside in
            if reduceMotion {
                hovering = inside
            } else {
                withAnimation(MacMotion.micro) {
                    hovering = inside
                }
            }
        }
        .shadow(
            color: .black.opacity(scheme == .dark ? 0.0 : 0.03),
            radius: 5,
            y: 2
        )
    }
}

// MARK: - Sign-In Option Row Label (with Hover Feedback)

private struct MacAccountSignInOptionLabel: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let iconColor: Color

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(iconColor.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(hovering ? .secondary : .tertiary)
                .offset(x: hovering && !reduceMotion ? 2 : 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(
            hovering ? Color.primary.opacity(scheme == .dark ? 0.05 : 0.03) : .clear
        )
        .contentShape(Rectangle())
        .onHover { inside in
            if reduceMotion {
                hovering = inside
            } else {
                withAnimation(MacMotion.micro) {
                    hovering = inside
                }
            }
        }
    }
}
