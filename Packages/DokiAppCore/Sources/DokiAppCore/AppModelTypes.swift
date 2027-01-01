import Foundation
import Observation
import DokiCore
import DokiDanmaku
import DokiPlayback


public enum AppTab: String, CaseIterable, Identifiable, Hashable {
    case discover
    /// Bangumi's anime directory, browsable without a keyword. It is a
    /// destination of its own; the followed-anime page stays `library`.
    case catalog
    case library
    case calendar
    case search
    case profile
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .discover: "发现"
        case .catalog: "番剧库"
        case .library: "追番"
        case .calendar: "日历"
        case .search: "搜索"
        case .profile: "我的"
        case .settings: "设置"
        }
    }

    public var systemImage: String {
        systemImage(selected: false)
    }

    public func systemImage(selected: Bool) -> String {
        switch self {
        case .discover: selected ? "safari.fill" : "safari"
        case .catalog: selected ? "square.stack.3d.up.fill" : "square.stack.3d.up"
        case .library: "books.vertical.fill"
        case .calendar: selected ? "calendar.badge.clock" : "calendar"
        case .search: "magnifyingglass"
        case .profile: selected ? "person.crop.circle.fill" : "person.crop.circle"
        case .settings: selected ? "gearshape.fill" : "gearshape"
        }
    }
}

public enum LibraryFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case watching
    case today
    case planned
    case completed
    case paused
    case dropped

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "全部"
        case .watching: "在看"
        case .today: "今日放送"
        case .planned: "想看"
        case .completed: "已看"
        case .paused: "搁置"
        case .dropped: "抛弃"
        }
    }
}

/// User-facing sort for the library wall. Applies consistently across every
/// category; activity ranks by the newest of local playback, Bangumi collection
/// updates, and local follow/watch changes.
public enum LibrarySort: String, CaseIterable, Identifiable, Codable {
    case activity
    case title

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .activity: "最近活动"
        case .title: "名称"
        }
    }
}

public enum AppearanceMode: String, CaseIterable, Identifiable, Codable, Hashable {
    case system
    case dark
    case light

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: "跟随系统"
        case .dark: "深色"
        case .light: "浅色"
        }
    }
}

public enum AppRoute: Hashable {
    case subject(String)
    case credit(Int, Bool)
    case subjectShelf(String, SubjectShelfKind)
    case discoveryShelf(String)
    case discoveryCollection(String)
    case discoveryAllCollections
    case discoveryStudio(String)
    case studioPerson(personID: Int, fallbackName: String)
    case discoveryRanking(String)
    case discoveryDarkHorses
    case tagBrowse(String)
    case integrationSettings
    case progressSyncSettings
    case offlinePacks
    case tmdbTokenEditor
    case danmakuCredentialEditor
    case sourceSettings
    case sourceSubscription
    case sourceDetail(String)
    case danmakuSettings
    case bangumiAuth
    case bangumiEmailLogin
    case bangumiTokenLogin
    case playbackHistory
    case playbackHistoryManage
    case about
    case diagnostics
    case storageSettings
    case appearanceSettings
    case notificationSettings
    case aiSettings
    case licenses
}

/// The last validated Bangumi profile, kept on disk so a cold/offline launch
/// still knows which account owns the local history before `/v0/me` returns.
public struct CachedBangumiAccount: Codable, Sendable, Equatable {
    public let id: Int
    public let username: String
    public let nickname: String
    public let avatar: String?
}

public enum SourceSwitchStart: Hashable, Sendable {
    case resume
    case confirmRestart
    case restart
}

public struct PlaybackRoute: Identifiable, Hashable {
    public let id: UUID
    public let subjectID: String
    public let episodeID: String
    public let episodeNumber: Int
    public let episodeSort: Double
    public let subjectTitle: String
    public let episodeTitle: String
    public let sourceID: String
    public let sourceDisplayName: String
    public let startAtSeconds: Double
    public let durationSeconds: Double
    public let mediaURL: URL?
    public var mediaUserAgent: String? = nil
    public var mediaHeaders: [String: String] = [:]
    public var mediaType: String? = nil
    public var requiresMediaProxy: Bool = false
    public var sourceSwitchStart: SourceSwitchStart?
    public let isRealSourcePreview: Bool

    /// Canonical episode sort number for display (e.g. `13` for continuation-numbered S2E1).
    public var displaySort: Double {
        episodeSort.isFinite && episodeSort >= 0 ? episodeSort : Double(max(0, episodeNumber))
    }

    public init(
        id: UUID = UUID(),
        subject: Subject,
        episode: Episode,
        sourceID: String,
        startAtSeconds: Double
    ) {
        self.id = id
        self.subjectID = subject.id
        self.episodeID = episode.id
        self.episodeNumber = episode.number
        self.episodeSort = EpisodeDisplayFormatter.effectiveSort(for: episode)
        self.subjectTitle = subject.title
        self.episodeTitle = episode.title
        self.sourceID = sourceID
        self.sourceDisplayName = "演示源"
        self.startAtSeconds = startAtSeconds
        self.durationSeconds = episode.durationSeconds
        self.mediaURL = nil
        self.isRealSourcePreview = false
    }

    public init(
        id: UUID = UUID(),
        episodeID: String,
        subjectID: String,
        subjectTitle: String,
        episodeNumber: Int,
        episodeSort: Double? = nil,
        episodeTitle: String,
        sourceID: String,
        sourceDisplayName: String,
        startAtSeconds: Double,
        durationSeconds: Double,
        mediaURL: URL
    ) {
        self.id = id
        self.subjectID = subjectID
        self.episodeID = episodeID
        self.episodeNumber = episodeNumber
        self.episodeSort = episodeSort ?? Double(episodeNumber)
        self.subjectTitle = subjectTitle
        self.episodeTitle = episodeTitle
        self.sourceID = sourceID
        self.sourceDisplayName = sourceDisplayName
        self.startAtSeconds = startAtSeconds
        self.durationSeconds = durationSeconds
        self.mediaURL = mediaURL
        self.isRealSourcePreview = true
    }

    /// Copy a route while changing only the start position, e.g. after an
    /// asynchronous source resolution so the resume position is the live
    /// position at the moment the new item actually loads.
    public init(copying route: PlaybackRoute, startAtSeconds: Double) {
        self.id = route.id
        self.subjectID = route.subjectID
        self.episodeID = route.episodeID
        self.episodeNumber = route.episodeNumber
        self.episodeSort = route.episodeSort
        self.subjectTitle = route.subjectTitle
        self.episodeTitle = route.episodeTitle
        self.sourceID = route.sourceID
        self.sourceDisplayName = route.sourceDisplayName
        self.startAtSeconds = startAtSeconds
        self.durationSeconds = route.durationSeconds
        self.mediaURL = route.mediaURL
        self.mediaUserAgent = route.mediaUserAgent
        self.mediaHeaders = route.mediaHeaders
        self.mediaType = route.mediaType
        self.requiresMediaProxy = route.requiresMediaProxy
        self.sourceSwitchStart = route.sourceSwitchStart
        self.isRealSourcePreview = route.isRealSourcePreview
    }
}

public extension PlaybackRoute {
    func withMedia(
        userAgent: String?,
        headers: [String: String],
        mediaType: String? = nil,
        requiresProxy: Bool = false
    ) -> PlaybackRoute {
        var copy = self
        copy.mediaUserAgent = userAgent
        copy.mediaHeaders = headers
        copy.mediaType = mediaType
        copy.requiresMediaProxy = requiresProxy
        return copy
    }
}

public struct DanmakuMapping: Codable, Hashable, Sendable {
    public let episodeID: String
    public var danmakuEpisodeID: String
    public var title: String
    public var revision: Int
    public var confirmed: Bool
    public var provenance: String
    public var updatedAt: Date

    public init(
        episodeID: String,
        danmakuEpisodeID: String,
        title: String,
        revision: Int,
        confirmed: Bool,
        provenance: String,
        updatedAt: Date = .now
    ) {
        self.episodeID = episodeID
        self.danmakuEpisodeID = danmakuEpisodeID
        self.title = title
        self.revision = revision
        self.confirmed = confirmed
        self.provenance = provenance
        self.updatedAt = updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        episodeID = try container.decode(String.self, forKey: .episodeID)
        danmakuEpisodeID = try container.decode(String.self, forKey: .danmakuEpisodeID)
        title = try container.decode(String.self, forKey: .title)
        revision = try container.decode(Int.self, forKey: .revision)
        confirmed = try container.decode(Bool.self, forKey: .confirmed)
        provenance = try container.decode(String.self, forKey: .provenance)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
    }
}

/// Per-source danmaku timeline offset with LWW timestamp for preference sync.
public struct DanmakuSourceOffset: Codable, Hashable, Sendable {
    public var seconds: Double
    public var updatedAt: Date

    public init(seconds: Double, updatedAt: Date = .now) {
        self.seconds = seconds
        self.updatedAt = updatedAt
    }
}

public struct DanmakuCandidate: Identifiable, Hashable {
    public let id: String
    public let danmakuEpisodeID: String
    public let title: String
    public let detail: String
    public let isRecommended: Bool
    public var confidence: SourceMatchConfidence? = nil
    public var animeID: Int? = nil
    public var animeTitle: String? = nil
    public var parsedEpisodeNumber: Double? = nil
    public var coordinateSystem: EpisodeChannelCoordinateSystem? = nil
}

public struct ToastMessage: Identifiable, Equatable {
    public let id = UUID()
    public let message: String
}

public enum HubConnectionState: Equatable {
    case demo
    case notConfigured
    case notChecked
    case checking
    case connected(String)
    case failed(String)

    public var title: String {
        switch self {
        case .demo: "演示模式"
        case .notConfigured: "未连接 Hub"
        case .notChecked: "待检查"
        case .checking: "正在检查"
        case .connected: "已连接"
        case .failed: "连接失败"
        }
    }

    public var detail: String {
        switch self {
        case .demo:
            "当前使用自造数据。填写 Hub 地址后可做一次真实 /health 检查。"
        case .notConfigured:
            "尚未填写 Doki Hub 地址。"
        case .notChecked:
            "地址已保存，尚未检查。"
        case .checking:
            "正在请求 Hub 的 /health。"
        case .connected(let version):
            "Hub 可达，版本 \(version)。"
        case .failed(let message):
            message
        }
    }

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var isBusy: Bool {
        if case .checking = self { return true }
        return false
    }
}
