#if os(macOS)
import AppKit
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

enum MacMenuBarPreferences {
    static let showMenuBarExtraKey = "doki.mac.showMenuBarExtra"
}

/// Deduplicated visibility backing for `MenuBarExtra(isInserted:)`.
/// Avoids macOS SwiftUI `@AppStorage`-on-`App` `AppGraph.graphDidChange` loops
/// when `MenuBarExtra` writes back the current boolean during scene setup.
@MainActor
@Observable
final class MacMenuBarVisibilityStore {
    static let shared = MacMenuBarVisibilityStore()

    var isVisible: Bool {
        didSet {
            guard isVisible != oldValue else { return }
            UserDefaults.standard.set(isVisible, forKey: MacMenuBarPreferences.showMenuBarExtraKey)
        }
    }

    var binding: Binding<Bool> {
        Binding(
            get: { self.isVisible },
            set: { newValue in
                guard self.isVisible != newValue else { return }
                self.isVisible = newValue
            }
        )
    }

    private init() {
        if UserDefaults.standard.object(forKey: MacMenuBarPreferences.showMenuBarExtraKey) == nil {
            self.isVisible = true
        } else {
            self.isVisible = UserDefaults.standard.bool(forKey: MacMenuBarPreferences.showMenuBarExtraKey)
        }
    }
}

/// Custom 18×18pt crisp vector template icon for macOS menu bar (`isTemplate = true`):
/// a sleek rounded geometric "D" with an optically centered rounded play triangle.
/// Idle uses a refined outline + filled play glyph; active playback flips to a solid
/// "D" silhouette with a clean knocked-out play triangle.
enum MacMenuBarBrandIcon {
    static func image(isPlaying: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)

            let dRect = CGRect(x: 2.1, y: 2.3, width: 13.8, height: 13.4)
            let outerD = roundedDPath(in: dRect, leftRadius: 2.8)
            let play = roundedPlayTrianglePath(
                leftX: isPlaying ? 6.45 : 6.65,
                rightX: isPlaying ? 12.15 : 11.95,
                midY: 9.0,
                halfHeight: isPlaying ? 3.2 : 2.95,
                cornerRadius: 0.75
            )

            ctx.setFillColor(NSColor.black.cgColor)
            ctx.setStrokeColor(NSColor.black.cgColor)

            if isPlaying {
                let combined = CGMutablePath()
                combined.addPath(outerD)
                combined.addPath(play)
                ctx.addPath(combined)
                ctx.fillPath(using: .evenOdd)
            } else {
                // Inset by half stroke width so outer edge matches filled silhouette exactly.
                let strokeWidth: CGFloat = 1.55
                let strokedD = roundedDPath(
                    in: dRect.insetBy(dx: strokeWidth / 2, dy: strokeWidth / 2),
                    leftRadius: 2.2
                )
                ctx.addPath(strokedD)
                ctx.setLineWidth(strokeWidth)
                ctx.setLineJoin(.round)
                ctx.setLineCap(.round)
                ctx.strokePath()

                ctx.addPath(play)
                ctx.fillPath()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func roundedDPath(in rect: CGRect, leftRadius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let rightRadius = rect.height / 2
        let rL = min(leftRadius, rightRadius)

        path.move(to: CGPoint(x: rect.minX + rL, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - rightRadius, y: rect.maxY))
        path.addArc(
            center: CGPoint(x: rect.maxX - rightRadius, y: rect.midY),
            radius: rightRadius,
            startAngle: .pi / 2,
            endAngle: -.pi / 2,
            clockwise: true
        )
        path.addLine(to: CGPoint(x: rect.minX + rL, y: rect.minY))
        path.addArc(
            tangent1End: CGPoint(x: rect.minX, y: rect.minY),
            tangent2End: CGPoint(x: rect.minX, y: rect.minY + rL),
            radius: rL
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - rL))
        path.addArc(
            tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
            tangent2End: CGPoint(x: rect.minX + rL, y: rect.maxY),
            radius: rL
        )
        path.closeSubpath()
        return path
    }

    private static func roundedPlayTrianglePath(
        leftX: CGFloat,
        rightX: CGFloat,
        midY: CGFloat,
        halfHeight: CGFloat,
        cornerRadius: CGFloat
    ) -> CGPath {
        let pTop = CGPoint(x: leftX, y: midY + halfHeight)
        let pRight = CGPoint(x: rightX, y: midY)
        let pBottom = CGPoint(x: leftX, y: midY - halfHeight)

        let path = CGMutablePath()
        path.move(to: CGPoint(x: leftX, y: midY))
        path.addArc(tangent1End: pTop, tangent2End: pRight, radius: cornerRadius)
        path.addArc(tangent1End: pRight, tangent2End: pBottom, radius: cornerRadius)
        path.addArc(tangent1End: pBottom, tangent2End: pTop, radius: cornerRadius)
        path.closeSubpath()
        return path
    }
}

struct MacMenuBarStatusLabel: View {
    let model: AppModel

    var body: some View {
        Image(nsImage: MacMenuBarBrandIcon.image(isPlaying: model.playerRoute != nil))
            .accessibilityLabel("Doki")
    }
}

struct MacMenuBarSceneContent: View {
    let model: AppModel

    var body: some View {
        MacMenuBarExtraContent(model: model)
            .tint(MacSidebarPalette.iconAccent)
            .environment(\.dokiPureBlackDark, model.pureBlackDark)
            .environment(\.dokiVisualEffectsLevel, model.visualEffectsLevel)
            .environment(\.dokiLoadingAnimationStyle, model.loadingAnimationStyle)
            .preferredColorScheme(model.appearanceMode.colorScheme)
    }
}

enum MacMenuBarScheduleScope: String, CaseIterable, Identifiable, Sendable {
    case following
    case allToday

    var id: String { rawValue }

    var title: String {
        switch self {
        case .following: "追更"
        case .allToday: "全部"
        }
    }
}

struct MacMenuBarScheduleEntry: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let posterAsset: String?
    let posterURL: URL?
    let accentHex: String
    let isNextUp: Bool
    let isFollowed: Bool
}

struct MacMenuBarScheduleSnapshot: Equatable, Sendable {
    let sectionTitle: String
    let canToggleScope: Bool
    let activeScope: MacMenuBarScheduleScope
    let items: [MacMenuBarScheduleEntry]
}

enum MacMenuBarSyncTone: Equatable, Sendable {
    case healthy
    case syncing
    case warning
    case muted
}

struct MacMenuBarSyncSummary: Equatable, Sendable {
    let text: String
    let detail: String
    let tone: MacMenuBarSyncTone
    let isBusy: Bool
}

enum MacMenuBarExtraLogic {
    static let popoverWidth: CGFloat = 336

    @MainActor
    static func scheduleSnapshot(
        from model: AppModel,
        requestedScope: MacMenuBarScheduleScope,
        now: Date = .now,
        limit: Int = 4
    ) -> MacMenuBarScheduleSnapshot {
        let discover = model.discoverSchedule
        let personalItems = discover.isPersonal ? Array(discover.items.prefix(limit)) : []
        let allTodayEntries = buildAllTodayEntries(from: model, now: now, limit: limit)

        let canToggle = !personalItems.isEmpty && !allTodayEntries.isEmpty
        let resolvedScope: MacMenuBarScheduleScope = if canToggle {
            requestedScope
        } else if !personalItems.isEmpty {
            .following
        } else {
            .allToday
        }

        if resolvedScope == .following, !personalItems.isEmpty {
            let hasToday = personalItems.contains { $0.dayLabel == "今天" }
            let hasTomorrow = personalItems.contains { $0.dayLabel == "明天" }
            let title: String = if hasToday && hasTomorrow {
                "追更排期"
            } else if hasToday {
                "今日追更"
            } else if hasTomorrow {
                "明日预告"
            } else {
                "追更排期"
            }
            let entries = personalItems.map { item in
                MacMenuBarScheduleEntry(
                    id: item.subject.id,
                    title: item.subject.title,
                    subtitle: MacRootView.sidebarAiringSubtitle(for: item),
                    posterAsset: item.subject.posterAsset,
                    posterURL: item.subject.preferredCardPosterURL,
                    accentHex: item.subject.accentHex,
                    isNextUp: item.isNext,
                    isFollowed: item.isFollowed
                )
            }
            return MacMenuBarScheduleSnapshot(
                sectionTitle: title,
                canToggleScope: canToggle,
                activeScope: .following,
                items: entries
            )
        }

        if !allTodayEntries.isEmpty {
            return MacMenuBarScheduleSnapshot(
                sectionTitle: "今日放送",
                canToggleScope: canToggle,
                activeScope: .allToday,
                items: allTodayEntries
            )
        }

        let fallback = Array(discover.items.prefix(limit))
        if !fallback.isEmpty {
            let hasTomorrow = fallback.contains { $0.dayLabel == "明天" }
            let entries = fallback.map { item in
                MacMenuBarScheduleEntry(
                    id: item.subject.id,
                    title: item.subject.title,
                    subtitle: MacRootView.sidebarAiringSubtitle(for: item),
                    posterAsset: item.subject.posterAsset,
                    posterURL: item.subject.preferredCardPosterURL,
                    accentHex: item.subject.accentHex,
                    isNextUp: item.isNext,
                    isFollowed: item.isFollowed
                )
            }
            return MacMenuBarScheduleSnapshot(
                sectionTitle: hasTomorrow ? "明日预告" : "近期放送",
                canToggleScope: false,
                activeScope: .allToday,
                items: entries
            )
        }

        return MacMenuBarScheduleSnapshot(
            sectionTitle: "今日放送",
            canToggleScope: false,
            activeScope: .allToday,
            items: []
        )
    }

    @MainActor
    static func buildAllTodayEntries(
        from model: AppModel,
        now: Date = .now,
        limit: Int = 4
    ) -> [MacMenuBarScheduleEntry] {
        let calendar = Calendar.current
        let nowComponents = calendar.dateComponents([.hour, .minute], from: now)
        let nowMinutes = (nowComponents.hour ?? 0) * 60 + (nowComponents.minute ?? 0)
        let subjects = model.calendarSortedSubjects(on: now, calendar: calendar)
        guard !subjects.isEmpty else { return [] }

        struct RankedCandidate {
            let subject: Subject
            let clockText: String?
            let sortMinutes: Int?
            let isUpcoming: Bool
            let isFollowed: Bool
        }

        let candidates: [RankedCandidate] = subjects.map { subject in
            let display = model.calendarAiringDisplay(for: subject, on: now, calendar: calendar)
            let validMinutes: Int? = if let mins = display?.sortMinutes, mins >= 0, mins < 24 * 60 {
                mins
            } else {
                nil
            }
            let clockText = extractClockText(from: display?.shortLabel, fallbackBroadcastTime: subject.broadcastTime)
            let isUpcoming = validMinutes.map { $0 > nowMinutes } ?? false
            return RankedCandidate(
                subject: subject,
                clockText: validMinutes != nil ? clockText : nil,
                sortMinutes: validMinutes,
                isUpcoming: isUpcoming,
                isFollowed: model.calendarIsFollowed(subject)
            )
        }

        // Prioritize upcoming today (soonest first), then aired today (most recently aired first),
        // then unannounced times (followed first). Never fabricate 0:00 for unknown slots.
        let sorted = candidates.sorted { lhs, rhs in
            let lBucket = lhs.sortMinutes == nil ? 2 : (lhs.isUpcoming ? 0 : 1)
            let rBucket = rhs.sortMinutes == nil ? 2 : (rhs.isUpcoming ? 0 : 1)
            if lBucket != rBucket { return lBucket < rBucket }
            switch lBucket {
            case 0:
                if let lm = lhs.sortMinutes, let rm = rhs.sortMinutes, lm != rm {
                    return lm < rm
                }
            case 1:
                if let lm = lhs.sortMinutes, let rm = rhs.sortMinutes, lm != rm {
                    return lm > rm
                }
            default:
                break
            }
            if lhs.isFollowed != rhs.isFollowed { return lhs.isFollowed }
            return lhs.subject.title.localizedStandardCompare(rhs.subject.title) == .orderedAscending
        }

        var assignedNext = false
        return sorted.prefix(limit).map { candidate in
            let isNext: Bool
            let subtitle: String
            if let clock = candidate.clockText, !clock.isEmpty {
                if candidate.isUpcoming && !assignedNext {
                    assignedNext = true
                    isNext = true
                    subtitle = "\(clock) · 下一部"
                } else if candidate.isUpcoming {
                    isNext = false
                    subtitle = clock
                } else {
                    isNext = false
                    subtitle = "\(clock) · 已播"
                }
            } else {
                isNext = false
                subtitle = "今日放送"
            }

            return MacMenuBarScheduleEntry(
                id: candidate.subject.id,
                title: candidate.subject.title,
                subtitle: subtitle,
                posterAsset: candidate.subject.posterAsset,
                posterURL: candidate.subject.preferredCardPosterURL,
                accentHex: candidate.subject.accentHex,
                isNextUp: isNext,
                isFollowed: candidate.isFollowed
            )
        }
    }

    static func extractClockText(from shortLabel: String?, fallbackBroadcastTime: String) -> String? {
        if let shortLabel {
            let cleaned = shortLabel
                .replacingOccurrences(of: "已播 ", with: "")
                .replacingOccurrences(of: "稍后 ", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.contains(":") {
                return cleaned
            }
        }
        let fallback = fallbackBroadcastTime.trimmingCharacters(in: .whitespacesAndNewlines)
        if fallback.contains(":"), fallback != "时间未公布" {
            return fallback
        }
        return nil
    }

    @MainActor
    static func syncSummary(from model: AppModel, now: Date = .now) -> MacMenuBarSyncSummary {
        let isBusy = model.isSyncingAll || model.progressSyncInFlight || model.preferenceSyncInFlight || model.syncBusy
        if isBusy {
            return MacMenuBarSyncSummary(
                text: "正在同步…",
                detail: "正在同步 Bangumi 与云端进度",
                tone: .syncing,
                isBusy: true
            )
        }
        if model.accountSessionExpired {
            return MacMenuBarSyncSummary(
                text: "登录已过期",
                detail: "点击重新授权 Bangumi",
                tone: .warning,
                isBusy: false
            )
        }
        let failedCount = model.bangumiFailedSyncCount
        if failedCount > 0 {
            return MacMenuBarSyncSummary(
                text: "Bangumi \(failedCount) 项待处理",
                detail: "点击打开同步设置查看失败项",
                tone: .warning,
                isBusy: false
            )
        }
        let pendingCount = model.bangumiPendingSyncCount
        if pendingCount > 0 && (model.directSyncFailures > 0 || model.directSyncLastError != nil) {
            return MacMenuBarSyncSummary(
                text: "Bangumi 同步失败",
                detail: "\(model.directSyncLastError ?? "写回失败") · \(pendingCount) 项待重试",
                tone: .warning,
                isBusy: false
            )
        }
        if let accountError = model.accountError {
            return MacMenuBarSyncSummary(
                text: "Bangumi 拉取异常",
                detail: accountError,
                tone: .warning,
                isBusy: false
            )
        }
        if pendingCount > 0 {
            return MacMenuBarSyncSummary(
                text: "Bangumi \(pendingCount) 项待同步",
                detail: "点击立即同步待传队列",
                tone: .warning,
                isBusy: false
            )
        }
        if model.progressSyncConfig.isEnabled, model.progressSyncConfig.isConfigured {
            if model.progressSyncState.lastError != nil || model.preferenceSyncState.lastError != nil {
                return MacMenuBarSyncSummary(
                    text: "云端同步异常",
                    detail: model.progressSyncState.lastError ?? model.preferenceSyncState.lastError ?? "点击重试同步",
                    tone: .warning,
                    isBusy: false
                )
            }
            if model.progressSyncUserKey == nil {
                return MacMenuBarSyncSummary(
                    text: "未登录 · 仅本机",
                    detail: "登录 Bangumi 后开启三端云同步",
                    tone: .muted,
                    isBusy: false
                )
            }
            if let relative = relativeSyncTime(since: model.lastUnifiedSyncAt ?? model.progressSyncState.lastSyncedAt, now: now) {
                return MacMenuBarSyncSummary(
                    text: "已同步 · \(relative)",
                    detail: "Bangumi 与云端同步已开启，点击立即同步",
                    tone: .healthy,
                    isBusy: false
                )
            }
            return MacMenuBarSyncSummary(
                text: "云端同步已开启",
                detail: "点击立即同步 Bangumi 与云端进度",
                tone: .healthy,
                isBusy: false
            )
        }
        if model.isBangumiSignedIn {
            if let relative = relativeSyncTime(since: model.lastUnifiedSyncAt, now: now) {
                return MacMenuBarSyncSummary(
                    text: "Bangumi 已同步 · \(relative)",
                    detail: "点击立即同步 Bangumi 收藏与进度",
                    tone: .healthy,
                    isBusy: false
                )
            }
            return MacMenuBarSyncSummary(
                text: "仅 Bangumi 同步",
                detail: "点击立即同步 Bangumi 收藏与进度",
                tone: .healthy,
                isBusy: false
            )
        }
        return MacMenuBarSyncSummary(
            text: "未登录 · 仅本机",
            detail: "登录 Bangumi 以同步追番与进度",
            tone: .muted,
            isBusy: false
        )
    }

    static func relativeSyncTime(since date: Date?, now: Date = .now) -> String? {
        guard let date else { return nil }
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 45 { return "刚刚" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes) 分钟前" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours) 小时前" }
        return "\(hours / 24) 天前"
    }
}

// MARK: - Main Popover View

struct MacMenuBarExtraContent: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    @State private var scheduleScope: MacMenuBarScheduleScope = .following

    private var syncSummary: MacMenuBarSyncSummary {
        MacMenuBarExtraLogic.syncSummary(from: model)
    }

    private var scheduleSnapshot: MacMenuBarScheduleSnapshot {
        MacMenuBarExtraLogic.scheduleSnapshot(from: model, requestedScope: scheduleScope)
    }

    var body: some View {
        let sync = syncSummary
        let schedule = scheduleSnapshot
        let continues = Array(model.continueWatching.prefix(3))

        VStack(alignment: .leading, spacing: 10) {
            headerBar(sync: sync)

            if let route = model.playerRoute {
                nowPlayingBanner(route: route)
            }

            continueWatchingSection(items: continues)

            Divider()
                .opacity(0.65)

            scheduleSection(snapshot: schedule)

            quickActionsRow

            Divider()
                .opacity(0.65)

            footerBar(sync: sync)
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(width: MacMenuBarExtraLogic.popoverWidth)
        .accessibilityIdentifier("mac-menubar-extra")
    }

    // MARK: - Header

    private func headerBar(sync: MacMenuBarSyncSummary) -> some View {
        HStack(spacing: 8) {
            Button {
                performAndDismiss {
                    bringMainWindowFront()
                    model.selectedTab = .profile
                }
            } label: {
                HStack(spacing: 8) {
                    ZStack(alignment: .bottomTrailing) {
                        if let avatarURL = model.profileAvatarURL {
                            DokiArtworkView(
                                assetName: nil,
                                title: model.profileDisplayName,
                                accentHex: "2C2D36",
                                remoteURL: avatarURL,
                                retainWhileLoading: true,
                                pixelLimit: 96,
                                animateTransition: true
                            )
                            .frame(width: 26, height: 26)
                            .clipShape(Circle())
                        } else {
                            ZStack {
                                Circle()
                                    .fill(MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency))
                                if model.isBangumiSignedIn {
                                    Image(systemName: "person.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Color.secondary)
                                } else {
                                    Image(nsImage: MacMenuBarBrandIcon.image(isPlaying: false))
                                        .renderingMode(.template)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 14, height: 14)
                                        .foregroundStyle(MacDesignTokens.accent(for: scheme))
                                }
                            }
                            .frame(width: 26, height: 26)
                        }

                        Circle()
                            .fill(dotColor(for: sync.tone))
                            .frame(width: 7, height: 7)
                            .overlay {
                                Circle()
                                    .strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.4)
                            }
                            .offset(x: 1, y: 1)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.isBangumiSignedIn ? model.profileDisplayName : "Doki")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(headerSubtitle)
                            .font(.caption2)
                            .foregroundStyle(model.accountSessionExpired ? .orange : .secondary)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("打开个人主页")
            .accessibilityIdentifier("mac-menubar-profile")

            Spacer(minLength: 6)

            MacMenuBarIconButton(
                systemImage: "magnifyingglass",
                help: "搜索番剧",
                accessibilityID: "mac-menubar-search"
            ) {
                performAndDismiss {
                    bringMainWindowFront()
                    model.selectedTab = .search
                }
            }

            MacMenuBarIconButton(
                systemImage: "arrow.triangle.2.circlepath",
                help: sync.detail,
                isSpinning: sync.isBusy,
                accessibilityID: "mac-menubar-sync-now"
            ) {
                guard !sync.isBusy else { return }
                if !model.isBangumiSignedIn || model.accountSessionExpired {
                    performAndDismiss {
                        bringMainWindowFront()
                        model.selectedTab = .profile
                        model.profilePath.append(.bangumiAuth)
                    }
                } else {
                    Task { await model.syncAll(trigger: .manual) }
                }
            }
        }
    }

    private var headerSubtitle: String {
        if model.accountSessionExpired {
            return "Bangumi 授权已过期"
        }
        if model.isBangumiSignedIn {
            return "Bangumi 追番助手"
        }
        return "游客模式 · 点击登录"
    }

    // MARK: - Dynamic Now Playing Banner

    private func nowPlayingBanner(route: PlaybackRoute) -> some View {
        HStack(spacing: 8) {
            Button {
                performAndDismiss {
                    bringPlayerWindowFront()
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(MacDesignTokens.accent(for: scheme))

                    VStack(alignment: .leading, spacing: 1) {
                        Text("正在播放")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(MacDesignTokens.accent(for: scheme))
                        Text("\(route.subjectTitle) · \(EpisodeDisplayFormatter.shortLabel(sort: route.displaySort))")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("切换到播放窗口")

            Button {
                performAndDismiss {
                    NotificationCenter.default.post(name: .dokiToggleMacFloatingPlayer, object: nil)
                }
            } label: {
                Label("悬浮窗", systemImage: "pip.enter")
                    .font(.caption2.weight(.semibold))
                    .labelStyle(.titleAndIcon)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.20 : 0.12),
                        in: Capsule()
                    )
                    .foregroundStyle(MacDesignTokens.accent(for: scheme))
            }
            .buttonStyle(MacMenuBarPressButtonStyle())
            .help("切换置顶带弹幕悬浮小窗")
            .accessibilityIdentifier("mac-menubar-toggle-floating")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            MacDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.34 : 0.24),
                    lineWidth: 0.7
                )
        }
        .accessibilityIdentifier("mac-menubar-now-playing")
    }

    // MARK: - Continue Watching Section

    private func continueWatchingSection(items: [ContinueWatchingItem]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("继续观看")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !items.isEmpty {
                    MacMenuBarLinkButton(title: "播放历史") {
                        performAndDismiss {
                            bringMainWindowFront()
                            model.selectedTab = .profile
                            if model.profilePath.last != .playbackHistory {
                                model.profilePath.append(.playbackHistory)
                            }
                        }
                    }
                }
            }

            if let primary = items.first {
                MacMenuBarContinueHeroCard(
                    model: model,
                    item: primary,
                    onPlay: {
                        performAndDismiss {
                            bringMainWindowFront()
                            model.resume(primary)
                        }
                    },
                    onOpenDetail: {
                        performAndDismiss {
                            bringMainWindowFront()
                            model.openSubjectFromAnyTab(primary.subject.id)
                        }
                    },
                    onHide: {
                        model.hideFromContinueWatching(primary)
                    }
                )

                let secondary = Array(items.dropFirst())
                if !secondary.isEmpty {
                    VStack(spacing: 2) {
                        ForEach(secondary, id: \.episode.id) { item in
                            MacMenuBarContinueCompactRow(
                                model: model,
                                item: item,
                                onPlay: {
                                    performAndDismiss {
                                        bringMainWindowFront()
                                        model.resume(item)
                                    }
                                },
                                onOpenDetail: {
                                    performAndDismiss {
                                        bringMainWindowFront()
                                        model.openSubjectFromAnyTab(item.subject.id)
                                    }
                                },
                                onHide: {
                                    model.hideFromContinueWatching(item)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, -6)
                }
            } else {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency))
                        Image(systemName: "play.tv")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 34, height: 34)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("暂无续播记录")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                        Text("看过的番剧会出现在这里一键续播")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 4)

                    Button("去发现") {
                        performAndDismiss {
                            bringMainWindowFront()
                            model.selectedTab = .discover
                        }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MacDesignTokens.ctaText(for: scheme))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(MacDesignTokens.ctaFill(for: scheme), in: Capsule())
                    .buttonStyle(MacMenuBarPressButtonStyle())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(
                    MacDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(MacDesignTokens.hairline(for: scheme), lineWidth: 0.6)
                }
                .accessibilityIdentifier("mac-menubar-continue-empty")
            }
        }
    }

    // MARK: - Schedule Section

    private func scheduleSection(snapshot: MacMenuBarScheduleSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(snapshot.sectionTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                if snapshot.canToggleScope {
                    MacMenuBarScopeToggle(selection: $scheduleScope)
                }

                Spacer(minLength: 4)

                MacMenuBarLinkButton(title: "日历") {
                    performAndDismiss {
                        bringMainWindowFront()
                        model.selectedTab = .calendar
                    }
                }
            }

            if snapshot.items.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "calendar")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("今日暂无排期，前往放送日历查看本周更新")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    MacDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .accessibilityIdentifier("mac-menubar-schedule-empty")
            } else {
                VStack(spacing: 2) {
                    ForEach(snapshot.items) { entry in
                        MacMenuBarScheduleRow(
                            entry: entry,
                            showFollowedBadge: snapshot.activeScope == .allToday && entry.isFollowed
                        ) {
                            performAndDismiss {
                                bringMainWindowFront()
                                model.openSubjectFromAnyTab(entry.id)
                            }
                        }
                    }
                }
                .padding(.horizontal, -6)
            }
        }
    }

    // MARK: - Quick Actions

    private var quickActionsRow: some View {
        HStack(spacing: 8) {
            MacMenuBarQuickActionButton(
                title: "我的追番",
                systemImage: "bookmark",
                accessibilityID: "mac-menubar-my-following"
            ) {
                performAndDismiss {
                    bringMainWindowFront()
                    model.selectedTab = .profile
                    model.profilePath.removeAll()
                }
            }

            MacMenuBarQuickActionButton(
                title: "问看板娘",
                systemImage: "sparkles",
                accessibilityID: "mac-menubar-open-ai"
            ) {
                performAndDismiss {
                    bringMainWindowFront()
                    NotificationCenter.default.post(name: .dokiMacOpenAIChat, object: nil)
                }
            }

            MacMenuBarQuickActionButton(
                title: "打开 Doki",
                systemImage: "macwindow",
                accessibilityID: "mac-menubar-open-app"
            ) {
                performAndDismiss {
                    bringMainWindowFront()
                }
            }
        }
    }

    // MARK: - Footer

    private func footerBar(sync: MacMenuBarSyncSummary) -> some View {
        HStack(spacing: 8) {
            Button {
                if sync.tone == .warning {
                    performAndDismiss {
                        bringMainWindowFront()
                        if model.accountSessionExpired {
                            model.selectedTab = .profile
                            model.profilePath.append(.bangumiAuth)
                        } else {
                            MacSettingsRouter.shared.select(.sync)
                            openSettings()
                        }
                    }
                } else if !sync.isBusy, model.isBangumiSignedIn {
                    Task { await model.syncAll(trigger: .manual) }
                } else if !model.isBangumiSignedIn {
                    performAndDismiss {
                        bringMainWindowFront()
                        model.selectedTab = .profile
                        model.profilePath.append(.bangumiAuth)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(dotColor(for: sync.tone))
                        .frame(width: 6, height: 6)
                    Text(sync.text)
                        .font(.caption2)
                        .foregroundStyle(sync.tone == .warning ? .orange : .secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(MacMenuBarSubtleFooterButtonStyle())
            .help(sync.detail)
            .accessibilityIdentifier("mac-menubar-sync-status")

            Spacer(minLength: 4)

            Button {
                performAndDismiss {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                }
            } label: {
                Text("设置")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
            }
            .buttonStyle(MacMenuBarSubtleFooterButtonStyle())
            .accessibilityIdentifier("mac-menubar-settings")

            Button {
                NSApp.terminate(nil)
            } label: {
                Text("退出")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
            }
            .buttonStyle(MacMenuBarSubtleFooterButtonStyle())
            .accessibilityIdentifier("mac-menubar-quit")
        }
    }

    // MARK: - Helpers

    private func dotColor(for tone: MacMenuBarSyncTone) -> Color {
        switch tone {
        case .healthy: MacDesignTokens.live(for: scheme)
        case .syncing: MacDesignTokens.accent(for: scheme)
        case .warning: .orange
        case .muted: .secondary.opacity(0.55)
        }
    }

    private func performAndDismiss(_ action: @escaping @MainActor () -> Void) {
        dismiss()
        DispatchQueue.main.async {
            action()
        }
    }

    private func bringMainWindowFront() {
        let playerWindow = MacPlayerWindowController.shared.playerWindow
        let mainWindows = NSApp.windows.filter { window in
            window !== playerWindow
                && window.canBecomeMain
                && (window.isVisible || window.isMiniaturized)
        }
        if let existing = mainWindows.first {
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            existing.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "main")
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func bringPlayerWindowFront() {
        if let playerWindow = MacPlayerWindowController.shared.playerWindow {
            if playerWindow.isMiniaturized {
                playerWindow.deminiaturize(nil)
            }
            playerWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            bringMainWindowFront()
        }
    }
}

// MARK: - Subviews

private struct MacMenuBarContinueHeroCard: View {
    @Bindable var model: AppModel
    let item: ContinueWatchingItem
    let onPlay: () -> Void
    let onOpenDetail: () -> Void
    let onHide: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var stillURL: URL? {
        model.episodeStillURL(subjectID: item.subject.id, episodeID: item.episode.bgmEpisodeId)
    }

    private var showsProgress: Bool {
        item.showsProgressBar
    }

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 10) {
                thumbnail
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.subject.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(item.episodeLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    metaRow
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(8)
            .background(
                MacDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency)
                    .opacity(hovering ? 1.35 : 1.0),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        MacDesignTokens.hairline(for: scheme, hovering: hovering),
                        lineWidth: hovering ? 0.9 : 0.6
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovering)
        }
        .buttonStyle(MacMenuBarPressButtonStyle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button(item.playTitle, systemImage: "play.fill", action: onPlay)
            Button("标记本集已看", systemImage: "checkmark.circle") {
                model.markWatched(item.episode, watched: true)
            }
            Button("查看详情", systemImage: "info.circle", action: onOpenDetail)
            Divider()
            Button("移出继续观看", systemImage: "eye.slash", role: .destructive, action: onHide)
        }
        .accessibilityIdentifier("mac-menubar-continue-hero")
    }

    private var thumbnail: some View {
        ZStack(alignment: .bottom) {
            Group {
                if let stillURL {
                    DokiArtworkView(
                        assetName: nil,
                        title: item.episodeLine,
                        accentHex: item.subject.accentHex,
                        remoteURL: stillURL,
                        retainWhileLoading: true,
                        pixelLimit: 240,
                        animateTransition: true
                    )
                } else {
                    ZStack {
                        LinearGradient(
                            colors: [
                                DokiTheme.accent(hex: item.subject.accentHex).opacity(0.62),
                                Color(dokiHex: "12141B")
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        HStack {
                            Spacer()
                            Text(String(format: "%02.0f", item.episode.sort))
                                .font(.system(size: 26, weight: .black, design: .rounded))
                                .foregroundStyle(.white.opacity(0.22))
                        }
                        .padding(.trailing, 8)
                    }
                }
            }
            .scaleEffect(hovering && !reduceMotion ? 1.04 : 1.0)
            .frame(width: 96, height: 54)

            if hovering {
                Color.black.opacity(0.22)
                    .frame(width: 96, height: 54)
                    .allowsHitTesting(false)

                Image(systemName: "play.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.94), in: Circle())
                    .shadow(color: .black.opacity(0.28), radius: 5, y: 1)
                    .frame(width: 96, height: 54)
                    .allowsHitTesting(false)
            }

            if showsProgress {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.white.opacity(0.28))
                        Rectangle()
                            .fill(MacDesignTokens.accent(for: scheme))
                            .frame(width: max(4, geo.size.width * min(max(item.fraction, 0), 1)))
                    }
                }
                .frame(height: 2.5)
            }
        }
        .frame(width: 96, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.16 : 0.10), lineWidth: 0.5)
        }
    }

    @ViewBuilder
    private var metaRow: some View {
        HStack(spacing: 5) {
            if let badge = item.statusBadge, item.isNextEpisode {
                Text(badge)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(MacDesignTokens.accent(for: scheme))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.20 : 0.12),
                        in: Capsule()
                    )
                Text("点击立即播放")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            } else if let remaining = item.remainingText {
                Text(remaining)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(MacDesignTokens.accent(for: scheme))
                    .lineLimit(1)
                if item.positionSeconds > 0 {
                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text("已看 \(PlaybackProgressPolicy.displayTime(item.positionSeconds))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            } else {
                Text(item.playTitle)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }
}

private struct MacMenuBarContinueCompactRow: View {
    @Bindable var model: AppModel
    let item: ContinueWatchingItem
    let onPlay: () -> Void
    let onOpenDetail: () -> Void
    let onHide: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var stillURL: URL? {
        model.episodeStillURL(subjectID: item.subject.id, episodeID: item.episode.bgmEpisodeId)
    }

    private var showsProgress: Bool {
        item.showsProgressBar
    }

    private var compactSubtitle: String {
        if let remaining = item.remainingText {
            return "\(item.episodeLine) · \(remaining)"
        }
        return item.episodeLine
    }

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 8) {
                ZStack(alignment: .bottom) {
                    Group {
                        if let stillURL {
                            DokiArtworkView(
                                assetName: nil,
                                title: "",
                                accentHex: item.subject.accentHex,
                                remoteURL: stillURL,
                                retainWhileLoading: true,
                                pixelLimit: 144,
                                animateTransition: true
                            )
                        } else {
                            ZStack {
                                LinearGradient(
                                    colors: [
                                        DokiTheme.accent(hex: item.subject.accentHex).opacity(0.55),
                                        Color(dokiHex: "12141B")
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                Text(String(format: "%02.0f", item.episode.sort))
                                    .font(.system(size: 13, weight: .black, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.28))
                            }
                        }
                    }
                    .scaleEffect(hovering && !reduceMotion ? 1.04 : 1.0)
                    .frame(width: 50, height: 28)

                    if showsProgress {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Color.white.opacity(0.26))
                                Rectangle()
                                    .fill(MacDesignTokens.accent(for: scheme))
                                    .frame(width: max(3, geo.size.width * min(max(item.fraction, 0), 1)))
                            }
                        }
                        .frame(height: 2)
                    }
                }
                .frame(width: 50, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.16 : 0.10), lineWidth: 0.5)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.subject.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(compactSubtitle)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "play.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(MacDesignTokens.accent(for: scheme))
                    .opacity(hovering ? 0.92 : 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                hovering ? Color.primary.opacity(scheme == .dark ? 0.085 : 0.055) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovering)
        }
        .buttonStyle(MacMenuBarPressButtonStyle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button(item.playTitle, systemImage: "play.fill", action: onPlay)
            Button("标记本集已看", systemImage: "checkmark.circle") {
                model.markWatched(item.episode, watched: true)
            }
            Button("查看详情", systemImage: "info.circle", action: onOpenDetail)
            Divider()
            Button("移出继续观看", systemImage: "eye.slash", role: .destructive, action: onHide)
        }
        .accessibilityIdentifier("mac-menubar-continue-\(item.episode.id)")
    }
}

private struct MacMenuBarScheduleRow: View {
    let entry: MacMenuBarScheduleEntry
    let showFollowedBadge: Bool
    let onOpen: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 9) {
                posterThumbnail

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(entry.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if showFollowedBadge {
                            Text("在追")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(MacDesignTokens.accent(for: scheme))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(
                                    MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.20 : 0.12),
                                    in: Capsule()
                                )
                        }
                    }

                    HStack(spacing: 4) {
                        if entry.isNextUp {
                            Circle()
                                .fill(MacDesignTokens.accent(for: scheme))
                                .frame(width: 5, height: 5)
                        }
                        Text(entry.subtitle)
                            .font(.caption2.weight(entry.isNextUp ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(entry.isNextUp ? MacDesignTokens.accent(for: scheme) : .secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 8)
                    .opacity(hovering ? 0.72 : 0)
                    .offset(x: hovering || reduceMotion ? 0 : -2)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                hovering ? Color.primary.opacity(scheme == .dark ? 0.085 : 0.055) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovering)
        }
        .buttonStyle(MacMenuBarPressButtonStyle())
        .onHover { hovering = $0 }
        .help("\(entry.title) · \(entry.subtitle)")
        .accessibilityIdentifier("mac-menubar-airing-\(entry.id)")
    }

    private var posterThumbnail: some View {
        Group {
            if entry.posterURL != nil || entry.posterAsset != nil {
                DokiArtworkView(
                    assetName: entry.posterAsset,
                    title: "",
                    accentHex: entry.accentHex,
                    remoteURL: entry.posterURL,
                    retainWhileLoading: true,
                    pixelLimit: 120,
                    animateTransition: true
                )
                .scaleEffect(hovering && !reduceMotion ? 1.04 : 1.0)
            } else {
                ZStack {
                    Color(dokiHex: entry.accentHex).opacity(scheme == .dark ? 0.28 : 0.16)
                    Image(systemName: "tv")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 24, height: 34)
        .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .strokeBorder(
                    Color.primary.opacity(hovering ? (scheme == .dark ? 0.26 : 0.16) : (scheme == .dark ? 0.16 : 0.10)),
                    lineWidth: 0.5
                )
        }
    }
}

private struct MacMenuBarScopeToggle: View {
    @Binding var selection: MacMenuBarScheduleScope
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MacMenuBarScheduleScope.allCases) { scope in
                let isSelected = selection == scope
                Button {
                    if reduceMotion {
                        selection = scope
                    } else {
                        withAnimation(MacMotion.snappy) {
                            selection = scope
                        }
                    }
                } label: {
                    Text(scope.title)
                        .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            isSelected
                                ? (scheme == .dark ? Color.white.opacity(0.14) : Color.white)
                                : Color.clear,
                            in: Capsule()
                        )
                        .shadow(color: isSelected && scheme == .light ? .black.opacity(0.08) : .clear, radius: 1.5, y: 0.5)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("mac-menubar-scope-\(scope.rawValue)")
            }
        }
        .padding(2)
        .background(
            MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
            in: Capsule()
        )
    }
}

private struct MacMenuBarQuickActionButton: View {
    let title: String
    let systemImage: String
    let accessibilityID: String
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hovering ? .primary : .secondary)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                MacDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency)
                    .opacity(hovering ? 1.35 : 1.0),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        MacDesignTokens.hairline(for: scheme, hovering: hovering),
                        lineWidth: hovering ? 0.9 : 0.6
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovering)
        }
        .buttonStyle(MacMenuBarPressButtonStyle())
        .onHover { hovering = $0 }
        .accessibilityIdentifier(accessibilityID)
    }
}

private struct MacMenuBarIconButton: View {
    let systemImage: String
    let help: String
    var isSpinning: Bool = false
    let accessibilityID: String
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isSpinning ? MacDesignTokens.accent(for: scheme) : (hovering ? .primary : .secondary))
                .symbolEffect(.rotate, options: .repeating, isActive: isSpinning && !reduceMotion)
                .frame(width: 26, height: 26)
                .background(
                    hovering ? Color.primary.opacity(scheme == .dark ? 0.11 : 0.07) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
        }
        .buttonStyle(MacMenuBarPressButtonStyle())
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityIdentifier(accessibilityID)
    }
}

private struct MacMenuBarLinkButton: View {
    let title: String
    let action: () -> Void

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 2) {
                Text(title)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(hovering ? .primary : .secondary)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct MacMenuBarPressButtonStyle: ButtonStyle {
    @Environment(\.dokiReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.982 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct MacMenuBarSubtleFooterButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                hovering ? Color.primary.opacity(scheme == .dark ? 0.09 : 0.06) : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
    }
}
#endif
