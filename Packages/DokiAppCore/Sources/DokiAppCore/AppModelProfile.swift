import Foundation
import DokiCore

/// Derived data for the two personal destinations. Views read these instead of
/// walking the catalog or the progress book themselves.
@MainActor
public extension AppModel {
    var profileIsSignedIn: Bool { isBangumiSignedIn }

    var profileDisplayName: String {
        if isBangumiSignedIn { return historyAccountTitle }
        return accountSessionExpired ? "登录已失效" : "未登录"
    }

    var profileHandle: String {
        if accountSessionExpired { return "请重新登录 Bangumi" }
        if let username = accountStatus?.bangumi?.username ?? cachedAccount?.username {
            return "@\(username) · Bangumi"
        }
        return isBangumiSignedIn ? "Bangumi" : "登录后同步收藏与已看"
    }

    var profileAvatarURL: URL? {
        let raw = accountStatus?.bangumi?.avatar ?? cachedAccount?.avatar
        guard let raw, !raw.isEmpty else { return nil }
        return bangumiRoutePolicy.imageURL(raw) ?? CatalogSubject.approvedImage(raw)
    }

    var profileLocalHistoryCount: Int {
        Set(progress.positions.values.map(\.subjectID)).count
    }

    var profileContinueItems: [ContinueWatchingItem] {
        Array(continueWatching.prefix(8))
    }

    var profileWatchingSubjects: [Subject] {
        Array(allFollowedSubjects.filter { $0.followState == .watching }.prefix(8))
    }

    /// Watching shelf rows with the same progress facts as the library wall.
    var profileWatchingEntries: [LibraryEntry] {
        Array(libraryEntries(filter: .watching, sort: .activity).prefix(8))
    }

    var profilePlannedEntries: [LibraryEntry] {
        Array(libraryEntries(filter: .planned, sort: .activity).prefix(8))
    }

    var profilePlannedCount: Int {
        libraryCounts[.planned] ?? 0
    }

    var settingsAccountValue: String {
        if isBangumiSignedIn { return "已登录" }
        return accountSessionExpired ? "授权已过期" : "未登录"
    }

    /// Short root-row value for 本机数据 (queue / caches stay on that page).
    var settingsStorageValue: String {
        let pending = bangumiPendingSyncCount
        if pending == 0 { return "无待同步" }
        return "\(pending) 项待同步"
    }

    var settingsReminderValue: String {
        guard airingRemindersAuthorized else { return "未开启权限" }
        let count = activeAiringReminderCount
        return count == 0 ? "未开启提醒" : "\(count) 部提醒"
    }

    var settingsHistoryValue: String {
        let count = profileLocalHistoryCount
        return count == 0 ? "暂无记录" : "本机 \(count) 部"
    }

    var settingsSourceValue: String {
        OnlineSourceSites.summary(onlineRules.map(\.name))
    }

    var settingsDanmakuValue: String {
        let power = danmakuPreferences.enabled ? "开" : "关"
        let cred: String = switch danmakuConfigurationState {
        case .saved: "已配置"
        case .builtIn: "已内置"
        case .notConfigured: "未配置"
        }
        return "\(power) · \(cred)"
    }

    var settingsAboutValue: String { appVersion }
}
