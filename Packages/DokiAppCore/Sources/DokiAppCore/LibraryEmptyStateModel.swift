import Foundation
import DokiCore

/// Navigation and recovery actions offered by a library empty state.
public enum LibraryEmptyAction: Equatable, Hashable, Sendable {
    case openAuth
    case openCatalog
    case openCalendar
    case retryCalendar
    case selectFilter(LibraryFilter)
}

/// One rendered button inside a library empty state.
public struct LibraryEmptyActionSpec: Equatable, Hashable, Sendable {
    public let title: String
    public let systemImage: String
    public let action: LibraryEmptyAction

    public init(title: String, systemImage: String, action: LibraryEmptyAction) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }
}

/// Presentation spec for the「我的追番」empty card. Shared across platforms so
/// each category explains why it is empty and points at the right next step
/// instead of forcing every category through one generic collection prompt.
public struct LibraryEmptyStateSpec: Equatable, Hashable, Sendable {
    public let systemImage: String
    public let title: String
    public let message: String
    public let primaryAction: LibraryEmptyActionSpec
    public let secondaryAction: LibraryEmptyActionSpec?

    public init(
        systemImage: String,
        title: String,
        message: String,
        primaryAction: LibraryEmptyActionSpec,
        secondaryAction: LibraryEmptyActionSpec? = nil
    ) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.primaryAction = primaryAction
        self.secondaryAction = secondaryAction
    }
}

@MainActor
public extension AppModel {
    /// Resolves the empty-state copy, symbol, and actions for the selected
    /// library category. When the whole library is empty, account state decides
    /// between guest sign-in, expired session, and signed-in discovery.
    func libraryEmptyStateSpec(for filter: LibraryFilter? = nil) -> LibraryEmptyStateSpec {
        let activeFilter = filter ?? libraryFilter
        let counts = libraryCounts
        let totalCount = counts[.all] ?? 0

        if totalCount == 0 {
            if accountSessionExpired {
                return LibraryEmptyStateSpec(
                    systemImage: "person.crop.circle.badge.exclamationmark",
                    title: "登录已失效",
                    message: "重新登录 Bangumi 后可恢复追番与收藏同步。",
                    primaryAction: LibraryEmptyActionSpec(
                        title: "重新登录 Bangumi",
                        systemImage: "person.crop.circle.badge.checkmark",
                        action: .openAuth
                    )
                )
            }
            if isBangumiSignedIn {
                return LibraryEmptyStateSpec(
                    systemImage: "books.vertical",
                    title: "还没有追番",
                    message: "在片库或首页挑几部作品加入在看，追番和进度会显示在这里。",
                    primaryAction: LibraryEmptyActionSpec(
                        title: "前往片库找番",
                        systemImage: "square.grid.2x2",
                        action: .openCatalog
                    )
                )
            }
            return LibraryEmptyStateSpec(
                systemImage: "books.vertical",
                title: "还没有追番",
                message: "登录 Bangumi 同步收藏，或在片库标记想看与在追。",
                primaryAction: LibraryEmptyActionSpec(
                    title: "登录 Bangumi",
                    systemImage: "person.crop.circle.badge.plus",
                    action: .openAuth
                ),
                secondaryAction: LibraryEmptyActionSpec(
                    title: "前往片库找番",
                    systemImage: "square.grid.2x2",
                    action: .openCatalog
                )
            )
        }

        let backToAll = LibraryEmptyActionSpec(
            title: "回到全部追番",
            systemImage: "square.grid.2x2",
            action: .selectFilter(.all)
        )
        let calendarKnown = usesFixtures || (!catalogDays.isEmpty && catalogError == nil)

        switch activeFilter {
        case .today:
            guard calendarKnown else {
                return LibraryEmptyStateSpec(
                    systemImage: "calendar.badge.exclamationmark",
                    title: "暂时无法确认今日放送",
                    message: "放送日程尚未加载或更新失败，可重试或先查看全部追番。",
                    primaryAction: LibraryEmptyActionSpec(
                        title: "重新加载",
                        systemImage: "arrow.clockwise",
                        action: .retryCalendar
                    ),
                    secondaryAction: backToAll
                )
            }
            return LibraryEmptyStateSpec(
                systemImage: "calendar.badge.clock",
                title: "今天没有追番放送",
                message: "今天关注的番都没有更新。可以查看今日全站放送时刻，或回到全部追番。",
                primaryAction: LibraryEmptyActionSpec(
                    title: "查看全站放送",
                    systemImage: "calendar",
                    action: .openCalendar
                ),
                secondaryAction: backToAll
            )
        case .watching:
            let primary: LibraryEmptyActionSpec
            if (counts[.planned] ?? 0) > 0 {
                primary = LibraryEmptyActionSpec(
                    title: "看看想看清单",
                    systemImage: "bookmark",
                    action: .selectFilter(.planned)
                )
            } else {
                primary = LibraryEmptyActionSpec(
                    title: "前往片库找番",
                    systemImage: "square.grid.2x2",
                    action: .openCatalog
                )
            }
            return LibraryEmptyStateSpec(
                systemImage: "play.circle",
                title: "还没有在看的番",
                message: "在追番或详情页把作品设为「在看」，续播进度与今日放送会集中在这里。",
                primaryAction: primary,
                secondaryAction: backToAll
            )
        case .planned:
            return LibraryEmptyStateSpec(
                systemImage: "bookmark",
                title: "想看清单还是空的",
                message: "遇到感兴趣的新番，在详情页点「想看」，之后就能从这里安排补番。",
                primaryAction: LibraryEmptyActionSpec(
                    title: "前往片库找番",
                    systemImage: "square.grid.2x2",
                    action: .openCatalog
                ),
                secondaryAction: backToAll
            )
        case .completed:
            let hasWatching = (counts[.watching] ?? 0) > 0
            return LibraryEmptyStateSpec(
                systemImage: "checkmark.circle",
                title: "还没有看完的作品",
                message: "看完最后话会自动归档，或在追番菜单手动标为「已看」。",
                primaryAction: hasWatching
                    ? LibraryEmptyActionSpec(
                        title: "看看在看",
                        systemImage: "play.circle",
                        action: .selectFilter(.watching)
                    )
                    : backToAll,
                secondaryAction: hasWatching ? backToAll : nil
            )
        case .paused:
            let hasWatching = (counts[.watching] ?? 0) > 0
            return LibraryEmptyStateSpec(
                systemImage: "pause.circle",
                title: "没有搁置的番",
                message: "暂时放一放的作品可设为「搁置」，随时能在这里捡回来。",
                primaryAction: backToAll,
                secondaryAction: hasWatching
                    ? LibraryEmptyActionSpec(
                        title: "看看在看",
                        systemImage: "play.circle",
                        action: .selectFilter(.watching)
                    )
                    : nil
            )
        case .dropped:
            let hasWatching = (counts[.watching] ?? 0) > 0
            return LibraryEmptyStateSpec(
                systemImage: "xmark.circle",
                title: "没有抛弃的番",
                message: "决定弃掉的作品可设为「抛弃」，以后也能在这里找回或重新追番。",
                primaryAction: backToAll,
                secondaryAction: hasWatching
                    ? LibraryEmptyActionSpec(
                        title: "看看在看",
                        systemImage: "play.circle",
                        action: .selectFilter(.watching)
                    )
                    : nil
            )
        case .all:
            return LibraryEmptyStateSpec(
                systemImage: "books.vertical",
                title: "暂无追番",
                message: "前往片库挑几部作品加入在看。",
                primaryAction: LibraryEmptyActionSpec(
                    title: "前往片库找番",
                    systemImage: "square.grid.2x2",
                    action: .openCatalog
                )
            )
        }
    }

    /// Executes an action from the shared empty-state card.
    func performLibraryEmptyAction(_ action: LibraryEmptyAction) {
        switch action {
        case .openAuth:
            if selectedTab != .profile { selectedTab = .profile }
            profilePath.append(.bangumiAuth)
        case .openCatalog:
            selectedTab = .catalog
        case .openCalendar:
            selectedTab = .calendar
        case .retryCalendar:
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.refreshResource(.calendar, force: true)
                await self.loadCalendarTimes(force: true)
            }
        case .selectFilter(let filter):
            libraryFilter = filter
            profileFocusID = LibraryFocus.filterID(filter)
        }
    }
}
