import Foundation

/// Top-level curated sections displayed on the redesigned Discover page across iOS, tvOS, and macOS.
public enum DiscoverySectionID: String, CaseIterable, Codable, Identifiable, Sendable {
    case schedule
    case wishAlerts
    case popularTopTen
    case darkHorses
    case personalSeeds
    case seasonForYou
    case bingeComplete
    case editorialCollections
    case studios
    case rankings
    case genres
    case creators
    case changeTaste

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .schedule: "追更时刻表"
        case .wishAlerts: "想看清单有动静"
        case .popularTopTen: "正在热播 TOP 10"
        case .darkHorses: "本周口碑黑马"
        case .personalSeeds: "因你喜欢的作品推荐"
        case .seasonForYou: "本季与你合拍"
        case .bingeComplete: "一口气刷完"
        case .editorialCollections: "Doki 策展特辑"
        case .studios: "名门动画厂牌"
        case .rankings: "殿堂榜单"
        case .genres: "按题材与氛围探索"
        case .creators: "焦点监督与声优"
        case .changeTaste: "换换口味"
        }
    }

    public var subtitle: String {
        switch self {
        case .schedule: "今日与明日更新动态，高亮下一部开播"
        case .wishAlerts: "想看列表里已完结或本季开播的番剧"
        case .popularTopTen: "Bangumi 全站热播榜第 1～10 名"
        case .darkHorses: "近半年开播、评分 7.4+ 的黑马横屏推荐"
        case .personalSeeds: "根据你的高分收藏与相似作品生成"
        case .seasonForYou: "本季新番中与你口味匹配的作品"
        case .bingeComplete: "已完结且符合你口味的佳作"
        case .editorialCollections: "\(DiscoveryCuration.allCollections().count) 套场景、改编来源与年代时光胶囊"
        case .studios: "京阿尼、飞碟社、吉卜力等 \(DiscoveryCuration.studios.count) 家厂牌代表作"
        case .rankings: "总榜、近年、电影、人气，外加短篇、冷门、近一年与长篇"
        case .genres: "\(DiscoveryCuration.genres.count) 个题材与氛围入口，点开直达预筛片库"
        case .creators: "殿堂级监督、脚本、配乐与声优作品图谱"
        case .changeTaste: "跳出舒适区，尝试平时少看的新方向"
        }
    }
}

/// Persistent visibility configuration for Discover sections ("自定义首页栏目").
public struct DiscoverySectionLayout: Codable, Equatable, Sendable {
    public var hiddenIDs: Set<String>

    public init(hiddenIDs: Set<String> = []) {
        self.hiddenIDs = hiddenIDs
    }

    public func isVisible(_ section: DiscoverySectionID) -> Bool {
        !hiddenIDs.contains(section.rawValue)
    }

    public mutating func setVisible(_ section: DiscoverySectionID, _ visible: Bool) {
        if visible {
            hiddenIDs.remove(section.rawValue)
        } else {
            hiddenIDs.insert(section.rawValue)
        }
    }

    public mutating func reset() {
        hiddenIDs.removeAll()
    }
}

/// A curated editorial collection backed by deterministic Bangumi search rules.
public struct DiscoveryEditorialCollection: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let badge: String
    public let accentHex: String
    public let query: DiscoveryQuery
    public let maxEpisodes: Int?
    public let minEpisodes: Int?
    /// Drops theatrical features so a short-form shelf does not repeat the movie hall.
    public let excludesMovies: Bool
    /// When set, a user tag only counts if Bangumi users applied it at least this often.
    public let minimumTagCount: Int?
    /// Apple calendar weekdays (1 = Sunday ... 7 = Saturday).
    public let preferredWeekdays: Set<Int>
    /// 1 = Spring (3-5), 2 = Summer (6-8), 3 = Autumn (9-11), 4 = Winter (12-2).
    public let preferredSeasons: Set<Int>
    public let isDecadeCapsule: Bool

    public init(
        id: String,
        title: String,
        subtitle: String,
        badge: String,
        accentHex: String,
        query: DiscoveryQuery,
        maxEpisodes: Int? = nil,
        minEpisodes: Int? = nil,
        excludesMovies: Bool = false,
        minimumTagCount: Int? = nil,
        preferredWeekdays: Set<Int> = [],
        preferredSeasons: Set<Int> = [],
        isDecadeCapsule: Bool = false
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
        self.accentHex = accentHex
        self.query = query
        self.maxEpisodes = maxEpisodes
        self.minEpisodes = minEpisodes
        self.excludesMovies = excludesMovies
        self.minimumTagCount = minimumTagCount
        self.preferredWeekdays = preferredWeekdays
        self.preferredSeasons = preferredSeasons
        self.isDecadeCapsule = isDecadeCapsule
    }

    /// Tight episode windows and weak user-tags are sparse on the first search page.
    public var wantsExtraPages: Bool {
        if let maxEpisodes, maxEpisodes <= 6 { return true }
        return minimumTagCount != nil
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public enum DiscoveryStudioSort: String, CaseIterable, Codable, Identifiable, Sendable {
    case score
    case heat
    case latest

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .score: "评分最高"
        case .heat: "热度最高"
        case .latest: "最新播出"
        }
    }

    public var bangumiSort: String {
        switch self {
        case .score: "rank"
        case .heat: "heat"
        // Bangumi POST /v0/search/subjects only accepts match/heat/rank/score
        // and rejects "date" with 400 "sort not supported". Use "heat" with
        // no rating/count floor so recent releases are included, then sort
        // client-side by air year descending.
        case .latest: "heat"
        }
    }
}

public struct DiscoveryStudio: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let englishName: String
    public let tagline: String
    public let bangumiTag: String
    public let accentHex: String
    public let bangumiPersonID: Int

    public init(
        id: String,
        name: String,
        englishName: String,
        tagline: String,
        bangumiTag: String,
        accentHex: String,
        bangumiPersonID: Int = 0
    ) {
        self.id = id
        self.name = name
        self.englishName = englishName
        self.tagline = tagline
        self.bangumiTag = bangumiTag
        self.accentHex = accentHex
        self.bangumiPersonID = bangumiPersonID
    }

    public var tmdbQueryName: String {
        switch id {
        case "kyoani": "Kyoto Animation"
        case "ufotable": "ufotable"
        case "mappa": "MAPPA"
        case "wit": "WIT STUDIO"
        case "cloverworks": "CloverWorks"
        case "bones": "BONES"
        case "shaft": "SHAFT"
        case "sciencesaru": "Science SARU"
        case "madhouse": "Madhouse"
        case "a1": "A-1 Pictures"
        case "paworks": "P.A.WORKS"
        case "trigger": "TRIGGER"
        case "ghibli": "Studio Ghibli"
        case "production-ig": "Production I.G"
        case "sunrise": "SUNRISE"
        case "gainax": "GAINAX"
        case "jcstaff": "J.C.STAFF"
        case "comixwave": "CoMix Wave Films"
        case "whitefox": "White Fox"
        case "davidproduction": "David Production"
        default: englishName
        }
    }

    public func query(sort: DiscoveryStudioSort = .score, at date: Date = .now) -> DiscoveryQuery {
        var filter = DiscoveryQuery.Filter(
            type: [2],
            nsfw: false,
            air_date: ["<=\(DiscoveryPolicy.day(date))"],
            rating: nil,
            rating_count: sort == .latest ? nil : [">=150"],
            tag: [bangumiTag]
        )
        if sort == .score {
            filter.rating = [">=6.5"]
        }
        return DiscoveryQuery(sort: sort.bangumiSort, filter: filter)
    }
}

public struct DiscoveryRanking: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let badge: String
    public let accentHex: String
    public let minEpisodes: Int?
    public let maxEpisodes: Int?
    public let excludesMovies: Bool

    public init(
        id: String,
        title: String,
        subtitle: String,
        badge: String,
        accentHex: String,
        minEpisodes: Int? = nil,
        maxEpisodes: Int? = nil,
        excludesMovies: Bool = false
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
        self.accentHex = accentHex
        self.minEpisodes = minEpisodes
        self.maxEpisodes = maxEpisodes
        self.excludesMovies = excludesMovies
    }

    /// Episode bounds are applied after the search, so those halls need more than one page.
    public var needsWiderScan: Bool {
        minEpisodes != nil || maxEpisodes != nil || excludesMovies
    }

    public func query(at date: Date = .now) -> DiscoveryQuery {
        let today = DiscoveryPolicy.day(date)
        let year = DiscoveryPolicy.calendar.component(.year, from: date)
        switch id {
        case "bgm-all-time":
            return DiscoveryQuery(
                sort: "rank",
                filter: .init(type: [2], nsfw: false, air_date: ["<=\(today)"], rating_count: [">=1000"])
            )
        case "recent-five-years":
            return DiscoveryQuery(
                sort: "rank",
                filter: .init(
                    type: [2],
                    nsfw: false,
                    air_date: [">=\(year - 5)-01-01", "<=\(today)"],
                    rating_count: [">=500"]
                )
            )
        case "anime-movies":
            return DiscoveryQuery(
                sort: "rank",
                filter: .init(
                    type: [2],
                    nsfw: false,
                    air_date: ["<=\(today)"],
                    rating: [">=7.0"],
                    rating_count: [">=500"],
                    tag: ["剧场版"]
                )
            )
        case "all-time-heat":
            return DiscoveryQuery(
                sort: "heat",
                filter: .init(
                    type: [2],
                    nsfw: false,
                    air_date: ["<=\(today)"],
                    rating: [">=7.0"],
                    rating_count: [">=2000"]
                )
            )
        case "short-complete":
            return DiscoveryQuery(
                sort: "rank",
                filter: .init(
                    type: [2],
                    nsfw: false,
                    air_date: ["<=\(today)"],
                    rating: [">=7.5"],
                    rating_count: [">=800"]
                )
            )
        case "hidden-acclaim":
            return DiscoveryQuery(
                sort: "score",
                filter: .init(
                    type: [2],
                    nsfw: false,
                    air_date: ["<=\(today)"],
                    rating: [">=7.8"],
                    rating_count: [">=300", "<2500"]
                )
            )
        case "past-year":
            let start = DiscoveryPolicy.day(
                DiscoveryPolicy.calendar.date(byAdding: .day, value: -365, to: date) ?? date
            )
            return DiscoveryQuery(
                sort: "rank",
                filter: .init(
                    type: [2],
                    nsfw: false,
                    air_date: [">=\(start)", "<=\(today)"],
                    rating_count: [">=200"]
                )
            )
        case "long-form":
            return DiscoveryQuery(
                sort: "rank",
                filter: .init(
                    type: [2],
                    nsfw: false,
                    air_date: ["<=\(today)"],
                    rating: [">=7.5"],
                    rating_count: [">=1000"]
                )
            )
        default:
            return DiscoveryQuery(
                sort: "rank",
                filter: .init(type: [2], nsfw: false, air_date: ["<=\(today)"], rating_count: [">=500"])
            )
        }
    }
}

public struct DiscoveryGenreEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let tag: String
    public let blurb: String
    public let accentHex: String

    public init(id: String, title: String, tag: String, blurb: String, accentHex: String) {
        self.id = id
        self.title = title
        self.tag = tag
        self.blurb = blurb
        self.accentHex = accentHex
    }
}

public struct DiscoveryCreator: Identifiable, Codable, Hashable, Sendable {
    public var id: Int { personID }
    public let personID: Int
    public let name: String
    public let role: String
    public let signature: String
    public let defaultAvatarURL: String?

    public init(
        personID: Int,
        name: String,
        role: String,
        signature: String,
        defaultAvatarURL: String? = nil
    ) {
        self.personID = personID
        self.name = name
        self.role = role
        self.signature = signature
        self.defaultAvatarURL = defaultAvatarURL
    }
}

public struct DiscoveryWishAlert: Identifiable, Hashable, Sendable {
    public enum ReasonKind: String, Hashable, Sendable {
        case airingThisSeason
        case completedReady
        case highRatedShort

        public var label: String {
            switch self {
            case .airingThisSeason: "本季开播中"
            case .completedReady: "已完结"
            case .highRatedShort: "高分短番"
            }
        }
    }

    public var id: String { subject.id }
    public let subject: Subject
    public let kind: ReasonKind
    public let badge: String

    public init(subject: Subject, kind: ReasonKind, badge: String) {
        self.subject = subject
        self.kind = kind
        self.badge = badge
    }
}

public struct DiscoveryScheduleItem: Identifiable, Hashable, Sendable {
    public var id: String { subject.id }
    public let subject: Subject
    public let dayLabel: String
    public let timeLabel: String
    public let statusLabel: String
    public let isNext: Bool
    public let isFollowed: Bool

    /// Whether the top time capsule adds distinct information beyond `statusLabel`.
    public var hasDistinctTimeBadge: Bool {
        let trimmed = timeLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != statusLabel
    }

    public init(
        subject: Subject,
        dayLabel: String,
        timeLabel: String,
        statusLabel: String,
        isNext: Bool,
        isFollowed: Bool
    ) {
        self.subject = subject
        self.dayLabel = dayLabel
        self.timeLabel = timeLabel
        self.statusLabel = statusLabel
        self.isNext = isNext
        self.isFollowed = isFollowed
    }
}

public struct DiscoveryRandomPick: Equatable, Sendable {
    public let subject: Subject
    public let reason: String

    public init(subject: Subject, reason: String) {
        self.subject = subject
        self.reason = reason
    }
}

/// Pure curation rules, seasonal rotation, and multi-format row builders for Discover.
public enum DiscoveryCuration {
    // MARK: - Editorial Collections (22 curated entries)

    public static func allCollections(at date: Date = .now) -> [DiscoveryEditorialCollection] {
        let today = DiscoveryPolicy.day(date)
        func q(
            sort: String = "score",
            tags: [String]? = nil,
            metaTags: [String]? = nil,
            rating: [String]? = [">=7.4"],
            count: [String]? = [">=500"],
            airDate: [String]? = nil
        ) -> DiscoveryQuery {
            DiscoveryQuery(
                sort: sort,
                filter: .init(
                    type: [2],
                    nsfw: false,
                    air_date: airDate ?? ["<=\(today)"],
                    rating: rating,
                    rating_count: count,
                    tag: tags,
                    meta_tags: metaTags
                )
            )
        }

        return [
            DiscoveryEditorialCollection(
                id: "weekend-binge-12",
                title: "周末一口气刷完",
                subtitle: "12 话以内高分完结佳作，两天轻松清仓",
                badge: "周末特辑",
                accentHex: "FB7299",
                query: q(sort: "score", rating: [">=7.7"], count: [">=800"]),
                maxEpisodes: 13,
                preferredWeekdays: [1, 6, 7]
            ),
            DiscoveryEditorialCollection(
                id: "original-masterpieces",
                title: "原创动画的想象力巅峰",
                subtitle: "不依附原作，用分镜与剧本一次讲完完整故事",
                badge: "原创精品",
                accentHex: "6366F1",
                query: q(sort: "score", tags: ["原创"], rating: [">=7.5"], count: [">=600"])
            ),
            DiscoveryEditorialCollection(
                id: "hidden-gems",
                title: "高口碑冷门遗珠",
                subtitle: "7.5 分以上却少有人提起的宝藏作品",
                badge: "遗珠挖掘",
                accentHex: "14B8A6",
                query: q(sort: "score", rating: [">=7.5"], count: [">=200", "<3000"])
            ),
            DiscoveryEditorialCollection(
                id: "movie-night",
                title: "剧场版视听之夜",
                subtitle: "两小时沉浸大银幕演出与配乐",
                badge: "剧场版",
                accentHex: "8B5CF6",
                query: q(sort: "score", tags: ["剧场版"], rating: [">=7.5"], count: [">=800"])
            ),
            DiscoveryEditorialCollection(
                id: "mind-bending-mystery",
                title: "烧脑悬疑与智斗反转",
                subtitle: "伏笔回收、群像推理与紧凑节奏",
                badge: "悬疑推理",
                accentHex: "0EA5E9",
                query: q(sort: "score", tags: ["悬疑"], rating: [">=7.4"], count: [">=500"])
            ),
            DiscoveryEditorialCollection(
                id: "cozy-healing",
                title: "下班放空 · 温柔治愈日常",
                subtitle: "没有焦虑与胃痛，安静陪伴你的空气感",
                badge: "治愈日常",
                accentHex: "10B981",
                query: q(sort: "score", tags: ["治愈"], rating: [">=7.4"], count: [">=500"])
            ),
            DiscoveryEditorialCollection(
                id: "sakuga-action",
                title: "作画爆炸 · 热血动作燃番",
                subtitle: "高帧率战斗场面与情绪拉满的名场面",
                badge: "高燃作画",
                accentHex: "EF4444",
                query: q(sort: "heat", tags: ["战斗"], rating: [">=7.3"], count: [">=1000"])
            ),
            DiscoveryEditorialCollection(
                id: "scifi-odyssey",
                title: "想象力远行 · 科幻巡礼",
                subtitle: "赛博朋克、星辰航线与近未来思辨",
                badge: "科幻世界",
                accentHex: "3B82F6",
                query: q(sort: "score", tags: ["科幻"], rating: [">=7.5"], count: [">=600"])
            ),
            DiscoveryEditorialCollection(
                id: "comedy-relief",
                title: "解压必看 · 高分喜剧",
                subtitle: "精准吐槽与停不下来的神经喜剧",
                badge: "轻松喜剧",
                accentHex: "F59E0B",
                query: q(sort: "score", tags: ["搞笑"], rating: [">=7.5"], count: [">=800"])
            ),
            DiscoveryEditorialCollection(
                id: "romance-heart",
                title: "心动时刻 · 恋爱物语",
                subtitle: "细腻情感推拉、青春告白与长情陪伴",
                badge: "恋爱物语",
                accentHex: "EC4899",
                query: q(sort: "score", tags: ["恋爱"], rating: [">=7.4"], count: [">=600"])
            ),
            DiscoveryEditorialCollection(
                id: "music-stage",
                title: "响彻舞台 · 音乐与乐队",
                subtitle: "Live 现场张力、古典演奏与摇滚少女",
                badge: "音乐舞台",
                accentHex: "A855F7",
                query: q(sort: "score", tags: ["音乐"], rating: [">=7.4"], count: [">=400"])
            ),
            DiscoveryEditorialCollection(
                id: "sports-spirit",
                title: "汗水与青春 · 运动竞技",
                subtitle: "把每一秒呼吸都献给赛场的纯粹热血",
                badge: "竞技之魂",
                accentHex: "F97316",
                query: q(sort: "score", tags: ["运动"], rating: [">=7.5"], count: [">=400"])
            ),
            DiscoveryEditorialCollection(
                id: "mecha-steel",
                title: "钢铁与星辰 · 机战精选",
                subtitle: "硬派机械设定与时代洪流下的人性",
                badge: "机战经典",
                accentHex: "64748B",
                query: q(sort: "score", tags: ["机战"], rating: [">=7.4"], count: [">=400"])
            ),
            DiscoveryEditorialCollection(
                id: "deduction-logic",
                title: "层层抽丝 · 经典推理",
                subtitle: "线索藏在每句对白里的硬核侦探剧",
                badge: "推理企划",
                accentHex: "0284C7",
                query: q(sort: "score", tags: ["推理"], rating: [">=7.3"], count: [">=300"])
            ),
            DiscoveryEditorialCollection(
                id: "yuri-bonds",
                title: "细腻羁绊 · 百合佳作",
                subtitle: "克制又动人的情感张力与微妙距离感",
                badge: "细腻情感",
                accentHex: "FB7185",
                query: q(sort: "score", tags: ["百合"], rating: [">=7.2"], count: [">=400"])
            ),
            DiscoveryEditorialCollection(
                id: "historical-epic",
                title: "历史画卷与时代群像",
                subtitle: "大时代背景下的命运交错与厚重叙事",
                badge: "历史群像",
                accentHex: "B45309",
                query: q(sort: "score", tags: ["历史"], rating: [">=7.4"], count: [">=300"])
            ),
            // 4 seasonal collections
            DiscoveryEditorialCollection(
                id: "spring-campus",
                title: "春风与校园物语",
                subtitle: "新学期、社团时光与闪闪发光的日常",
                badge: "春季特企",
                accentHex: "F472B6",
                query: q(sort: "score", tags: ["校园", "青春"], rating: [">=7.4"], count: [">=500"]),
                preferredSeasons: [1]
            ),
            DiscoveryEditorialCollection(
                id: "summer-adventure",
                title: "蝉鸣与奇幻冒险",
                subtitle: "盛夏旅途、未知大陆与少年少女的出走",
                badge: "夏季特企",
                accentHex: "06B6D4",
                query: q(sort: "score", tags: ["奇幻", "冒险"], rating: [">=7.4"], count: [">=500"]),
                preferredSeasons: [2]
            ),
            DiscoveryEditorialCollection(
                id: "autumn-drama",
                title: "秋日深度剧情巡礼",
                subtitle: "适合静心品味的立体角色与情感弧光",
                badge: "秋季特企",
                accentHex: "EA580C",
                query: q(sort: "score", tags: ["剧情"], rating: [">=7.5"], count: [">=500"]),
                preferredSeasons: [3]
            ),
            DiscoveryEditorialCollection(
                id: "winter-warmth",
                title: "冬日暖炉与陪伴日常",
                subtitle: "窝在被炉里看一集就很幸福的慢节奏番",
                badge: "冬季特企",
                accentHex: "38BDF8",
                query: q(sort: "score", tags: ["日常", "治愈"], rating: [">=7.4"], count: [">=400"]),
                preferredSeasons: [4]
            ),
            // 6 golden-year time capsules
            DiscoveryEditorialCollection(
                id: "capsule-2011",
                title: "时光胶囊 · 2011 神仙打架",
                subtitle: "石头门、小圆、未闻花名、回转企鹅罐同台的一年",
                badge: "年代回顾",
                accentHex: "8B5CF6",
                query: q(sort: "score", rating: [">=7.2"], count: [">=800"], airDate: [">=2011-01-01", "<=2011-12-31"]),
                isDecadeCapsule: true
            ),
            DiscoveryEditorialCollection(
                id: "capsule-2014",
                title: "时光胶囊 · 2014 佳作大年",
                subtitle: "白箱、四月谎言、野良神与乒乓留下的记忆",
                badge: "年代回顾",
                accentHex: "F59E0B",
                query: q(sort: "score", rating: [">=7.2"], count: [">=800"], airDate: [">=2014-01-01", "<=2014-12-31"]),
                isDecadeCapsule: true
            ),
            DiscoveryEditorialCollection(
                id: "capsule-2016",
                title: "时光胶囊 · 2016 高分爆发年",
                subtitle: "灵能百分百、你的名字、昭和元禄落语心中",
                badge: "年代回顾",
                accentHex: "3B82F6",
                query: q(sort: "score", rating: [">=7.2"], count: [">=800"], airDate: [">=2016-01-01", "<=2016-12-31"]),
                isDecadeCapsule: true
            ),
            DiscoveryEditorialCollection(
                id: "capsule-2018",
                title: "时光胶囊 · 2018 宝藏巡礼",
                subtitle: "比宇宙更远的地方、强风吹拂与摇曳露营",
                badge: "年代回顾",
                accentHex: "10B981",
                query: q(sort: "score", rating: [">=7.2"], count: [">=800"], airDate: [">=2018-01-01", "<=2018-12-31"]),
                isDecadeCapsule: true
            ),
            DiscoveryEditorialCollection(
                id: "capsule-2021",
                title: "时光胶囊 · 2021 风格化之年",
                subtitle: "奇巧计程车、86、赛马娘第二季与无职转生",
                badge: "年代回顾",
                accentHex: "EF4444",
                query: q(sort: "score", rating: [">=7.2"], count: [">=800"], airDate: [">=2021-01-01", "<=2021-12-31"]),
                isDecadeCapsule: true
            ),
            DiscoveryEditorialCollection(
                id: "capsule-2023",
                title: "时光胶囊 · 2023 近年高峰",
                subtitle: "芙莉莲、迷宫饭前的铺垫与我推、跃动青春",
                badge: "年代回顾",
                accentHex: "EC4899",
                query: q(sort: "score", rating: [">=7.2"], count: [">=800"], airDate: [">=2023-01-01", "<=2023-12-31"]),
                isDecadeCapsule: true
            ),
            DiscoveryEditorialCollection(
                id: "manga-adaptations",
                title: "漫画改编天花板",
                subtitle: "从原作到镜头，仍然站得住的漫画改",
                badge: "漫画改",
                accentHex: "E11D48",
                query: q(sort: "score", metaTags: ["漫画改"], rating: [">=7.6"], count: [">=800"])
            ),
            DiscoveryEditorialCollection(
                id: "light-novel-adaptations",
                title: "轻小说改编精选",
                subtitle: "文字铺开的世界，被动画认真讲完",
                badge: "轻改",
                accentHex: "F472B6",
                query: q(sort: "score", tags: ["轻改"], rating: [">=7.4"], count: [">=500"])
            ),
            DiscoveryEditorialCollection(
                id: "game-adaptations",
                title: "游戏改编佳作",
                subtitle: "互动作品里长出来的高分动画",
                badge: "游戏改",
                accentHex: "6366F1",
                query: q(sort: "score", metaTags: ["游戏改"], rating: [">=7.4"], count: [">=500"])
            ),
            DiscoveryEditorialCollection(
                id: "novel-adaptations",
                title: "小说与文库改编",
                subtitle: "小说与文库被搬上屏幕的那一批",
                badge: "小说改",
                accentHex: "B45309",
                query: q(sort: "score", metaTags: ["小说改"], rating: [">=7.4"], count: [">=500"])
            ),
            DiscoveryEditorialCollection(
                id: "three-episode-gems",
                title: "三话入魂",
                subtitle: "两到六话的短篇与 OVA，不收剧场版",
                badge: "超短篇",
                accentHex: "FB7185",
                query: q(sort: "score", rating: [">=7.6"], count: [">=400"]),
                maxEpisodes: 6,
                minEpisodes: 2,
                excludesMovies: true
            ),
            DiscoveryEditorialCollection(
                id: "ova-selections",
                title: "OVA 精选",
                subtitle: "正片之外仍被认真做成的外传与原创",
                badge: "OVA",
                accentHex: "0F766E",
                query: q(sort: "score", metaTags: ["OVA"], rating: [">=7.4"], count: [">=400"])
            ),
            DiscoveryEditorialCollection(
                id: "capsule-1990s",
                title: "时光胶囊 · 九零年代",
                subtitle: "攻壳、福音战士与灌篮高手的手绘年代",
                badge: "年代回顾",
                accentHex: "78716C",
                query: q(sort: "score", rating: [">=7.2"], count: [">=800"], airDate: [">=1990-01-01", "<=1999-12-31"]),
                isDecadeCapsule: true
            ),
            DiscoveryEditorialCollection(
                id: "capsule-2000s",
                title: "时光胶囊 · 零零年代",
                subtitle: "千年女优、凉宫春日与死亡笔记铺开的十年",
                badge: "年代回顾",
                accentHex: "0369A1",
                query: q(sort: "score", rating: [">=7.2"], count: [">=800"], airDate: [">=2000-01-01", "<=2009-12-31"]),
                isDecadeCapsule: true
            ),
            DiscoveryEditorialCollection(
                id: "capsule-2010s",
                title: "时光胶囊 · 一零年代",
                subtitle: "白箱、进击的巨人与你的名字留下的十年",
                badge: "年代回顾",
                accentHex: "7C3AED",
                query: q(sort: "score", rating: [">=7.2"], count: [">=800"], airDate: [">=2010-01-01", "<=2019-12-31"]),
                isDecadeCapsule: true
            ),
            DiscoveryEditorialCollection(
                id: "food-hearth",
                title: "美食与市井烟火",
                subtitle: "下厨、觅食，把日子过出香味",
                badge: "美食",
                accentHex: "D97706",
                query: q(sort: "score", metaTags: ["美食"], rating: [">=7.2"], count: [">=300"])
            ),
            DiscoveryEditorialCollection(
                id: "aftertaste",
                title: "致郁之后的余韵",
                subtitle: "看完会安静一会儿的高口碑作品",
                badge: "致郁",
                accentHex: "6D28D9",
                query: q(sort: "score", tags: ["致郁"], rating: [">=7.4"], count: [">=400"]),
                minimumTagCount: 200
            ),
            DiscoveryEditorialCollection(
                id: "ghost-stories",
                title: "怪谈与惊悚之夜",
                subtitle: "真正被标成恐怖，而不是顺手一提",
                badge: "怪谈",
                accentHex: "334155",
                query: q(sort: "score", tags: ["恐怖"], rating: [">=7.0"], count: [">=150"]),
                minimumTagCount: 60
            )
        ]
    }

    public static func collection(id: String, at date: Date = .now) -> DiscoveryEditorialCollection? {
        allCollections(at: date).first { $0.id == id }
    }

    /// Card-sized slice of a collection's search page: TV/anime only, no NSFW,
    /// keeping the collection's episode ceiling. The scheduling refresh and the
    /// lazy preview fill on「全部策展特辑」share these rules so a card never
    /// advertises an entry the collection detail page would hide.
    public static func isTheatrical(_ item: CatalogSubject) -> Bool {
        if item.platform == "剧场版" { return true }
        return item.tags?.contains { $0.name == "剧场版" } == true
    }

    public static func episodeCount(_ item: CatalogSubject) -> Int {
        item.total_episodes ?? item.eps ?? 0
    }

    /// Strength of the collection's own user tags on this entry. Meta-tag shelves pass nil.
    public static func tagStrength(_ item: CatalogSubject, matching names: [String]) -> Int {
        guard !names.isEmpty else { return 0 }
        return (item.tags ?? []).reduce(0) { partial, tag in
            guard names.contains(tag.name) else { return partial }
            return max(partial, tag.count ?? 0)
        }
    }

    public static func previewEntries(
        _ entries: [CatalogSubject],
        for collection: DiscoveryEditorialCollection,
        limit: Int = 6
    ) -> [CatalogSubject] {
        let names = collection.query.filter.tag ?? []
        let matched = entries.filter { item in
            guard item.type == 2, item.nsfw != true, item.id > 0 else { return false }
            if collection.excludesMovies, isTheatrical(item) { return false }
            let count = episodeCount(item)
            if let minEpisodes = collection.minEpisodes, count < minEpisodes { return false }
            if let maxEpisodes = collection.maxEpisodes {
                if count <= 0 || count > maxEpisodes { return false }
            }
            if let minimum = collection.minimumTagCount, tagStrength(item, matching: names) < minimum {
                return false
            }
            return true
        }
        let ordered: [CatalogSubject]
        if collection.minimumTagCount != nil {
            ordered = matched.enumerated().sorted { lhs, rhs in
                let left = tagStrength(lhs.element, matching: names)
                let right = tagStrength(rhs.element, matching: names)
                if left != right { return left > right }
                return lhs.offset < rhs.offset
            }.map(\.element)
        } else {
            ordered = matched
        }
        return Array(ordered.prefix(max(0, limit)))
    }

    public static func rankingEntries(
        _ entries: [CatalogSubject],
        for ranking: DiscoveryRanking,
        limit: Int = 15
    ) -> [CatalogSubject] {
        let matched = entries.filter { item in
            guard item.type == 2, item.nsfw != true, item.id > 0 else { return false }
            if ranking.excludesMovies, isTheatrical(item) { return false }
            let count = episodeCount(item)
            if let minEpisodes = ranking.minEpisodes, count < minEpisodes { return false }
            if let maxEpisodes = ranking.maxEpisodes {
                if count <= 0 || count > maxEpisodes { return false }
            }
            return true
        }
        return Array(matched.prefix(max(0, limit)))
    }

    public static func currentSeasonSlot(at date: Date) -> Int {
        let month = DiscoveryPolicy.calendar.component(.month, from: date)
        switch month {
        case 3...5: return 1
        case 6...8: return 2
        case 9...11: return 3
        default: return 4
        }
    }

    /// Homepage featured row. The order is fixed for one Asia/Shanghai calendar day.
    ///
    /// - Slot 1: weekend binge on Friday–Sunday, otherwise this season's collection.
    /// - Slot 2: one scenario collection.
    /// - Slot 3: a golden-year capsule, advancing one capsule per day.
    /// - Slots 4–6: three more scenario collections.
    ///
    /// Scenario slots stride through the regular pool so catalog neighbors do not
    /// sit together. The context card is left out of that pool.
    public static func featuredCollections(at date: Date = .now, limit: Int = 6) -> [DiscoveryEditorialCollection] {
        guard limit > 0 else { return [] }
        let all = allCollections(at: date)
        let weekday = DiscoveryPolicy.calendar.component(.weekday, from: date)
        let season = currentSeasonSlot(at: date)
        let day = DiscoveryPolicy.dayIndex(date)

        let capsules = all.filter(\.isDecadeCapsule)
        let seasonal = all.filter { $0.preferredSeasons.contains(season) }
        let regular = all.filter { !$0.isDecadeCapsule && $0.preferredSeasons.isEmpty }

        let context: DiscoveryEditorialCollection?
        if [1, 6, 7].contains(weekday) {
            context = all.first { $0.id == "weekend-binge-12" }
        } else if !seasonal.isEmpty {
            context = seasonal[positiveModulo(DiscoveryPolicy.week(date), seasonal.count)]
        } else {
            context = nil
        }

        let pool = regular.filter { $0.id != context?.id }
        let editorials = stridePicks(from: pool, day: day, count: 4)

        var row: [DiscoveryEditorialCollection] = []
        var used = Set<String>()
        func append(_ item: DiscoveryEditorialCollection?) {
            guard let item, used.insert(item.id).inserted else { return }
            row.append(item)
        }

        append(context)
        append(editorials.first)
        if !capsules.isEmpty {
            append(capsules[positiveModulo(day, capsules.count)])
        }
        for item in editorials.dropFirst() {
            append(item)
        }
        for item in pool where row.count < limit {
            append(item)
        }
        for item in all where row.count < limit {
            append(item)
        }
        return Array(row.prefix(limit))
    }

    /// Walk `pool` by 5 so one day's picks are spread across the catalog.
    /// The start advances 3 entries per Shanghai day. A stride that cycles
    /// inside a subgroup finishes the request in catalog order.
    private static func stridePicks(
        from pool: [DiscoveryEditorialCollection],
        day: Int,
        count: Int,
        gap: Int = 5
    ) -> [DiscoveryEditorialCollection] {
        guard !pool.isEmpty, count > 0, gap > 0 else { return [] }
        let size = pool.count
        let start = positiveModulo(day * 3, size)
        var picks: [DiscoveryEditorialCollection] = []
        var seen = Set<String>()
        var step = 0
        while picks.count < count && step < size {
            let item = pool[positiveModulo(start + step * gap, size)]
            if seen.insert(item.id).inserted {
                picks.append(item)
            }
            step += 1
        }
        if picks.count < count {
            for item in pool where picks.count < count {
                if seen.insert(item.id).inserted {
                    picks.append(item)
                }
            }
        }
        return picks
    }

    private static func positiveModulo(_ value: Int, _ modulus: Int) -> Int {
        guard modulus > 0 else { return 0 }
        let remainder = value % modulus
        return remainder >= 0 ? remainder : remainder + modulus
    }

    // MARK: - 12 Curated Anime Studios

    public static let studios: [DiscoveryStudio] = [
        DiscoveryStudio(id: "kyoani", name: "京都动画", englishName: "Kyoto Animation", tagline: "细腻光影与青春物语", bangumiTag: "京阿尼", accentHex: "3B82F6", bangumiPersonID: 2481),
        DiscoveryStudio(id: "ufotable", name: "ufotable", englishName: "飞碟社", tagline: "电影级特效与光影演出", bangumiTag: "ufotable", accentHex: "8B5CF6", bangumiPersonID: 3059),
        DiscoveryStudio(id: "mappa", name: "MAPPA", englishName: "MAPPA", tagline: "高密度动作与张力分镜", bangumiTag: "MAPPA", accentHex: "EF4444", bangumiPersonID: 7357),
        DiscoveryStudio(id: "wit", name: "WIT STUDIO", englishName: "霸权社", tagline: "史诗作画与宏大叙事", bangumiTag: "WITSTUDIO", accentHex: "10B981", bangumiPersonID: 8481),
        DiscoveryStudio(id: "cloverworks", name: "CloverWorks", englishName: "CloverWorks", tagline: "青春群像与精致演技", bangumiTag: "CloverWorks", accentHex: "EC4899", bangumiPersonID: 32356),
        DiscoveryStudio(id: "bones", name: "BONES", englishName: "骨头社", tagline: "流体动作与原创灵魂", bangumiTag: "BONES", accentHex: "F59E0B", bangumiPersonID: 44),
        DiscoveryStudio(id: "shaft", name: "SHAFT", englishName: "新房 / 沙夫特", tagline: "几何构图与先锋视觉", bangumiTag: "SHAFT", accentHex: "E11D48", bangumiPersonID: 2751),
        DiscoveryStudio(id: "sciencesaru", name: "Science SARU", englishName: "科学猴", tagline: "奔放线条与实验想象", bangumiTag: "ScienceSARU", accentHex: "F97316", bangumiPersonID: 26100),
        DiscoveryStudio(id: "madhouse", name: "MADHOUSE", englishName: "疯房子", tagline: "跨越时代的高产名门", bangumiTag: "MADHOUSE", accentHex: "6366F1", bangumiPersonID: 603),
        DiscoveryStudio(id: "a1", name: "A-1 Pictures", englishName: "A-1 Pictures", tagline: "多元题材与稳定制作", bangumiTag: "A-1Pictures", accentHex: "0EA5E9", bangumiPersonID: 3525),
        DiscoveryStudio(id: "paworks", name: "P.A.WORKS", englishName: "P.A.WORKS", tagline: "工作女孩与实景美学", bangumiTag: "P.A.WORKS", accentHex: "14B8A6", bangumiPersonID: 5917),
        DiscoveryStudio(id: "trigger", name: "TRIGGER", englishName: "扳机社", tagline: "极速张力与燃系浪漫", bangumiTag: "TRIGGER", accentHex: "FB7185", bangumiPersonID: 8008),
        DiscoveryStudio(id: "ghibli", name: "吉卜力", englishName: "Studio Ghibli", tagline: "手绘童话与人文寓言", bangumiTag: "吉卜力", accentHex: "16A34A", bangumiPersonID: 2216),
        DiscoveryStudio(id: "production-ig", name: "Production I.G", englishName: "I.G 社", tagline: "写实分镜与成人向剧情", bangumiTag: "Production.I.G", accentHex: "0F766E", bangumiPersonID: 1286),
        DiscoveryStudio(id: "sunrise", name: "SUNRISE", englishName: "日升", tagline: "机战宇宙与长篇原创", bangumiTag: "SUNRISE", accentHex: "EA580C", bangumiPersonID: 189),
        DiscoveryStudio(id: "gainax", name: "GAINAX", englishName: "盖那社", tagline: "实验精神与时代原创", bangumiTag: "GAINAX", accentHex: "BE123C", bangumiPersonID: 93),
        DiscoveryStudio(id: "jcstaff", name: "J.C.STAFF", englishName: "J.C.社", tagline: "轻改叙事与稳定制作", bangumiTag: "J.C.STAFF", accentHex: "0284C7", bangumiPersonID: 390),
        DiscoveryStudio(id: "comixwave", name: "CoMix Wave", englishName: "CoMix Wave Films", tagline: "光影、云与青春恋爱", bangumiTag: "CoMixWave", accentHex: "38BDF8", bangumiPersonID: 2153),
        DiscoveryStudio(id: "whitefox", name: "WHITE FOX", englishName: "白狐", tagline: "轻改质感与人物演出", bangumiTag: "WHITEFOX", accentHex: "94A3B8", bangumiPersonID: 7512),
        DiscoveryStudio(id: "davidproduction", name: "David Production", englishName: "DP 社", tagline: "漫画改的高密度动作", bangumiTag: "DavidProduction", accentHex: "CA8A04", bangumiPersonID: 6331)
    ]

    public static func studio(id: String) -> DiscoveryStudio? {
        studios.first { $0.id == id }
    }

    public static func studio(personID: Int) -> DiscoveryStudio? {
        guard personID > 0 else { return nil }
        return studios.first { $0.bangumiPersonID == personID }
    }

    private static let studioAliasTable: [String: String] = [
        "京都アニメーション": "kyoani",
        "京都动画": "kyoani",
        "京阿尼": "kyoani",
        "kyoto animation": "kyoani",
        "kyoani": "kyoani",
        "ufotable": "ufotable",
        "飞碟社": "ufotable",
        "mappa": "mappa",
        "wit studio": "wit",
        "witstudio": "wit",
        "霸权社": "wit",
        "cloverworks": "cloverworks",
        "bones": "bones",
        "ボンズ": "bones",
        "骨头社": "bones",
        "shaft": "shaft",
        "シャフト": "shaft",
        "science saru": "sciencesaru",
        "サイエンスsaru": "sciencesaru",
        "科学猴": "sciencesaru",
        "madhouse": "madhouse",
        "マッドハウス": "madhouse",
        "疯房子": "madhouse",
        "a-1 pictures": "a1",
        "a-1pictures": "a1",
        "p.a.works": "paworks",
        "paworks": "paworks",
        "trigger": "trigger",
        "トリガー": "trigger",
        "扳机社": "trigger",
        "スタジオジブリ": "ghibli",
        "studio ghibli": "ghibli",
        "吉卜力": "ghibli",
        "吉卜力工作室": "ghibli",
        "production i.g": "production-ig",
        "production.i.g": "production-ig",
        "sunrise": "sunrise",
        "サンライズ": "sunrise",
        "日升": "sunrise",
        "gainax": "gainax",
        "ガイナックス": "gainax",
        "j.c.staff": "jcstaff",
        "comix wave films": "comixwave",
        "comix wave": "comixwave",
        "コミックス・ウェーブ・フィルム": "comixwave",
        "white fox": "whitefox",
        "whitefox": "whitefox",
        "david production": "davidproduction",
        "davidproduction": "davidproduction"
    ]

    public static func studio(matchingName raw: String) -> DiscoveryStudio? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        if let id = studioAliasTable[normalized] {
            return studio(id: id)
        }
        return studios.first {
            $0.name.lowercased() == normalized
                || $0.englishName.lowercased() == normalized
                || $0.bangumiTag.lowercased() == normalized
        }
    }

    public static func studioAliases(for studioID: String) -> [String] {
        studioAliasTable.compactMap { alias, id in
            id == studioID ? alias : nil
        }
    }

    /// Matches curated studios by exact/prefix/substring match against Chinese name,
    /// English name, Bangumi tag, and known nicknames (e.g. "京" -> 京都动画, "飞碟" -> ufotable).
    public static func matchingStudios(
        for rawQuery: String,
        limit: Int = 8
    ) -> [(studio: DiscoveryStudio, strength: Int)] {
        let normalized = (rawQuery.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? rawQuery)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
        guard !normalized.isEmpty, limit > 0 else { return [] }

        var scored: [(studio: DiscoveryStudio, strength: Int, index: Int)] = []
        for (index, studio) in studios.enumerated() {
            let candidates = [studio.name, studio.englishName, studio.bangumiTag]
                + studioAliases(for: studio.id)
            var best = 0
            for raw in candidates {
                let candidate = raw.lowercased().replacingOccurrences(of: " ", with: "")
                if candidate == normalized {
                    best = 3
                    break
                } else if candidate.hasPrefix(normalized) {
                    best = max(best, 2)
                } else if candidate.contains(normalized) {
                    best = max(best, 1)
                }
            }
            if best > 0 {
                scored.append((studio, best, index))
            }
        }
        return scored
            .sorted { lhs, rhs in
                if lhs.strength != rhs.strength { return lhs.strength > rhs.strength }
                return lhs.index < rhs.index
            }
            .prefix(limit)
            .map { ($0.studio, $0.strength) }
    }

    // MARK: - 4 Hall-of-Fame Rankings

    public static let rankings: [DiscoveryRanking] = [
        DiscoveryRanking(id: "bgm-all-time", title: "Bangumi 动画总榜", subtitle: "千人评定 · 全站口碑天花板", badge: "总榜", accentHex: "F59E0B"),
        DiscoveryRanking(id: "recent-five-years", title: "近五年高分榜", subtitle: "现代画风与近年口碑巅峰", badge: "近五年", accentHex: "3B82F6"),
        DiscoveryRanking(id: "anime-movies", title: "动画电影殿堂", subtitle: "剧场版高分代表作集结", badge: "电影榜", accentHex: "8B5CF6"),
        DiscoveryRanking(id: "all-time-heat", title: "人气热追总榜", subtitle: "全站热度与观看人数之最", badge: "人气榜", accentHex: "FB7299"),
        DiscoveryRanking(id: "short-complete", title: "短篇完结榜", subtitle: "十三话以内的高分完结，不含剧场版", badge: "短篇", accentHex: "14B8A6", maxEpisodes: 13, excludesMovies: true),
        DiscoveryRanking(id: "hidden-acclaim", title: "冷门口碑榜", subtitle: "高分，但讨论声量还不大", badge: "冷门", accentHex: "0F766E"),
        DiscoveryRanking(id: "past-year", title: "近一年新番榜", subtitle: "过去一年开播、口碑已经站稳", badge: "近一年", accentHex: "FB7185"),
        DiscoveryRanking(id: "long-form", title: "长篇神作榜", subtitle: "二十六话以上，值得慢慢看完", badge: "长篇", accentHex: "6366F1", minEpisodes: 26)
    ]

    public static func ranking(id: String) -> DiscoveryRanking? {
        rankings.first { $0.id == id }
    }

    // MARK: - 12 Genre Fan Entries

    public static let genres: [DiscoveryGenreEntry] = [
        DiscoveryGenreEntry(id: "fantasy", title: "奇幻", tag: "奇幻", blurb: "未知大陆", accentHex: "8B5CF6"),
        DiscoveryGenreEntry(id: "scifi", title: "科幻", tag: "科幻", blurb: "星海远行", accentHex: "3B82F6"),
        DiscoveryGenreEntry(id: "mystery", title: "悬疑", tag: "悬疑", blurb: "伏笔反转", accentHex: "0284C7"),
        DiscoveryGenreEntry(id: "healing", title: "治愈", tag: "治愈", blurb: "安静陪伴", accentHex: "10B981"),
        DiscoveryGenreEntry(id: "romance", title: "恋爱", tag: "恋爱", blurb: "心动长情", accentHex: "EC4899"),
        DiscoveryGenreEntry(id: "comedy", title: "搞笑", tag: "搞笑", blurb: "轻松解压", accentHex: "F59E0B"),
        DiscoveryGenreEntry(id: "campus", title: "校园", tag: "校园", blurb: "社团青春", accentHex: "FB7185"),
        DiscoveryGenreEntry(id: "action", title: "战斗", tag: "战斗", blurb: "高燃作画", accentHex: "EF4444"),
        DiscoveryGenreEntry(id: "mecha", title: "机战", tag: "机战", blurb: "钢铁星辰", accentHex: "64748B"),
        DiscoveryGenreEntry(id: "music", title: "音乐", tag: "音乐", blurb: "舞台现场", accentHex: "A855F7"),
        DiscoveryGenreEntry(id: "sports", title: "运动", tag: "运动", blurb: "汗水赛场", accentHex: "F97316"),
        DiscoveryGenreEntry(id: "slice-of-life", title: "日常", tag: "日常", blurb: "细水长流", accentHex: "14B8A6"),
        DiscoveryGenreEntry(id: "adventure", title: "冒险", tag: "冒险", blurb: "远征出走", accentHex: "0891B2"),
        DiscoveryGenreEntry(id: "passion", title: "热血", tag: "热血", blurb: "情绪拉满", accentHex: "B91C1C"),
        DiscoveryGenreEntry(id: "aftertaste", title: "致郁", tag: "致郁", blurb: "余韵很重", accentHex: "6D28D9"),
        DiscoveryGenreEntry(id: "food", title: "美食", tag: "美食", blurb: "烟火料理", accentHex: "B45309"),
        DiscoveryGenreEntry(id: "idol", title: "偶像", tag: "偶像", blurb: "舞台出道", accentHex: "DB2777"),
        DiscoveryGenreEntry(id: "horror", title: "恐怖", tag: "恐怖", blurb: "怪谈惊悚", accentHex: "334155"),
        DiscoveryGenreEntry(id: "magic", title: "魔法", tag: "魔法", blurb: "咒术学院", accentHex: "4F46E5"),
        DiscoveryGenreEntry(id: "isekai", title: "异世界", tag: "异世界", blurb: "转生穿越", accentHex: "0D9488")
    ]

    /// Extracts up to 3 distinct cover URLs for a genre card purely from already-loaded subjects (zero extra network calls).
    public static func genrePosterURLs(
        for tag: String,
        from subjects: [Subject],
        limit: Int = 3
    ) -> [URL] {
        var urls: [URL] = []
        var seenIDs = Set<String>()
        for subject in subjects where subject.genres.contains(tag) {
            guard seenIDs.insert(subject.id).inserted,
                  let url = subject.preferredCardPosterURL ?? subject.posterURL else { continue }
            urls.append(url)
            if urls.count >= limit { return urls }
        }
        return urls
    }

    // MARK: - 12 Verified Bangumi Creators

    public static let creators: [DiscoveryCreator] = [
        DiscoveryCreator(personID: 1040, name: "宫崎骏", role: "监督", signature: "吉卜力灵魂", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/c8/2c/1040_prsn_sSa17.jpg"),
        DiscoveryCreator(personID: 2064, name: "新海诚", role: "监督", signature: "光影与云端", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/1c/06/2064_prsn_KT8q7.jpg"),
        DiscoveryCreator(personID: 1313, name: "今敏", role: "监督", signature: "梦境蒙太奇", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/e7/4c/1313_prsn_A93R6.jpg"),
        DiscoveryCreator(personID: 3687, name: "山田尚子", role: "监督", signature: "细腻青春演出", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/b1/80/3687_prsn_uOGZV.jpg"),
        DiscoveryCreator(personID: 2280, name: "汤浅政明", role: "监督", signature: "流体视觉美学", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/2b/b7/2280_prsn_SU6hz.jpg"),
        DiscoveryCreator(personID: 100, name: "渡边信一郎", role: "监督", signature: "爵士与浪游", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/9e/9f/100_prsn_18rgR.jpg"),
        DiscoveryCreator(personID: 3505, name: "虚渊玄", role: "脚本", signature: "宿命与思辨", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/07/a3/3505_prsn_xJ0q6.jpg"),
        DiscoveryCreator(personID: 3103, name: "泽野弘之", role: "音乐", signature: "史诗燃系配乐", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/40/5b/3103_prsn_W9hIj.jpg"),
        DiscoveryCreator(personID: 14186, name: "牛尾宪辅", role: "音乐", signature: "电子情绪音景", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/0c/b6/14186_prsn_y17DM.jpg"),
        DiscoveryCreator(personID: 4765, name: "花泽香菜", role: "声优", signature: "经典清亮声线", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/ae/ff/4765_prsn_04olO.jpg"),
        DiscoveryCreator(personID: 3977, name: "津田健次郎", role: "声优", signature: "低沉质感声线", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/29/aa/3977_prsn_j4CoM.jpg"),
        DiscoveryCreator(personID: 4232, name: "神谷浩史", role: "声优", signature: "高辨识度名役", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/96/fa/4232_prsn_bBAP2.jpg")
    ]

    /// Extended verified creator roster for Search idle rotation & 0ms local lookup,
    /// keeping `creators` at 12 for Discover's lightweight curation pass.
    public static let searchSpotlightCreators: [DiscoveryCreator] = creators + [
        DiscoveryCreator(personID: 17491, name: "高桥李依", role: "声优", signature: "灵动百变主役", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/bd/56/17491_prsn_1PkIP.jpg"),
        DiscoveryCreator(personID: 4895, name: "早见沙织", role: "声优", signature: "清澈治愈名演", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/a6/95/4895_prsn_M2Nm0.jpg"),
        DiscoveryCreator(personID: 5764, name: "松冈祯丞", role: "声优", signature: "热血爆发声线", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/91/77/5764_prsn_njsm3.jpg"),
        DiscoveryCreator(personID: 5076, name: "悠木碧", role: "声优", signature: "张力拉满演技派", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/b9/be/5076_prsn_l44k5.jpg"),
        DiscoveryCreator(personID: 4513, name: "杉田智和", role: "声优", signature: "吐槽之魂名台词", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/72/98/4513_prsn_o6DbE.jpg"),
        DiscoveryCreator(personID: 4697, name: "宫野真守", role: "声优", signature: "舞台感染力声线", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/fa/cc/4697_prsn_1t8UM.jpg"),
        DiscoveryCreator(personID: 4244, name: "泽城美雪", role: "声优", signature: "御姐少年全能声线", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/96/b0/4244_prsn_Igahi.jpg"),
        DiscoveryCreator(personID: 7575, name: "种崎敦美", role: "声优", signature: "芙莉莲与阿尼亚", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/7a/a7/7575_prsn_8TJlL.jpg"),
        DiscoveryCreator(personID: 6724, name: "内田真礼", role: "声优", signature: "元气少女代表声线", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/4c/23/6724_prsn_DIyje.jpg"),
        DiscoveryCreator(personID: 692, name: "新房昭之", role: "监督", signature: "先锋演出与45度角", defaultAvatarURL: "https://lain.bgm.tv/r/400/pic/crt/l/b6/64/692_prsn_l90y8.jpg")
    ]

    /// Big editorial covers. The first shelf keeps its top title. Each later
    /// shelf skips a title, or the same backdrop, already used earlier in the
    /// row, then prefers a title that already has landscape art.
    public static func distinctCollectionCovers(for shelves: [[Subject]]) -> [Subject?] {
        var usedIDs = Set<String>()
        var usedArt = Set<String>()
        return shelves.map { subjects in
            let unused = subjects.filter { candidate in
                !usedIDs.contains(candidate.id) && !usedArt.contains(artworkIdentity(candidate))
            }
            let pick = unused.first { $0.backdropURL != nil || $0.backdropAsset != nil }
                ?? unused.first
                ?? subjects.first
            if let pick {
                usedIDs.insert(pick.id)
                usedArt.insert(artworkIdentity(pick))
            }
            return pick
        }
    }

    private static func artworkIdentity(_ subject: Subject) -> String {
        if let backdrop = subject.backdropURL?.absoluteString, !backdrop.isEmpty { return "b:\(backdrop)" }
        if let asset = subject.backdropAsset, !asset.isEmpty { return "ba:\(asset)" }
        if let poster = subject.preferredHeroPosterURL?.absoluteString, !poster.isEmpty { return "p:\(poster)" }
        if let asset = subject.posterAsset, !asset.isEmpty { return "pa:\(asset)" }
        return "id:\(subject.id)"
    }

    // MARK: - Dark Horse Query & Filter

    public static func darkHorseQuery(at date: Date = .now) -> DiscoveryQuery {
        let today = DiscoveryPolicy.day(date)
        let sixMonthsAgo = DiscoveryPolicy.day(
            DiscoveryPolicy.calendar.date(byAdding: .month, value: -6, to: date) ?? date
        )
        return DiscoveryQuery(
            sort: "heat",
            filter: .init(
                type: [2],
                nsfw: false,
                air_date: [">=\(sixMonthsAgo)", "<=\(today)"],
                rating: [">=7.4"],
                rating_count: [">=150"]
            )
        )
    }

    public static func filterDarkHorses(
        _ candidates: [CatalogSubject],
        excluding excludedIDs: Set<String>,
        at date: Date = .now,
        limit: Int = 10
    ) -> [CatalogSubject] {
        let today = DiscoveryPolicy.day(date)
        let sixMonthsAgo = DiscoveryPolicy.day(
            DiscoveryPolicy.calendar.date(byAdding: .month, value: -6, to: date) ?? date
        )
        var seen = Set<Int>()
        let valid = candidates.filter { subject in
            guard subject.type == 2, subject.nsfw != true, subject.id > 0,
                  seen.insert(subject.id).inserted,
                  !excludedIDs.contains("bgm-\(subject.id)") else { return false }
            let air = subject.date ?? subject.air_date ?? ""
            guard DiscoveryPolicy.validDate(air), air >= sixMonthsAgo, air <= today else { return false }
            let score = subject.rating?.score ?? 0
            let votes = subject.rating?.total ?? 0
            return score >= 7.4 && votes >= 150
        }
        return Array(valid.sorted { lhs, rhs in
            let lScore = (lhs.rating?.score ?? 0) + min(0.8, log10(Double(max(1, lhs.collection?.doing ?? 1))) * 0.16)
            let rScore = (rhs.rating?.score ?? 0) + min(0.8, log10(Double(max(1, rhs.collection?.doing ?? 1))) * 0.16)
            return lScore == rScore ? lhs.id < rhs.id : lScore > rScore
        }.prefix(limit))
    }

    // MARK: - Plan A: Curated Hero Lineup + Honest Top 10

    /// Plan A Hero lineup:
    /// - Slot 1 is always Trending #1 (`全站热播 #1`) so cold-start hero artwork paints fastest.
    /// - Remaining slots interleave dark horses, personal season/taste hits, high-rated season picks, and top trending titles without duplicates.
    public static func buildHeroLineup(
        popular: [Subject],
        darkHorses: [Subject],
        seasonPicks: [Subject],
        personalPicks: [Subject],
        limit: Int = 6
    ) -> [(subject: Subject, badge: String)] {
        guard limit > 0 else { return [] }
        var result: [(subject: Subject, badge: String)] = []
        var seen = Set<String>()
        var seenTitles = Set<String>()

        func add(_ subject: Subject?, badge: String) -> Bool {
            guard result.count < limit, let subject else { return false }
            guard !seen.contains(subject.id), !seenTitles.contains(subject.title) else { return false }
            seen.insert(subject.id)
            seenTitles.insert(subject.title)
            result.append((subject, badge))
            return true
        }

        if let lead = popular.first {
            _ = add(lead, badge: "全站热播 #1")
        }

        if let personal = personalPicks.first(where: { !seen.contains($0.id) && !seenTitles.contains($0.title) }) {
            _ = add(personal, badge: "为你精选 · 与你合拍")
        }

        if let darkHorse = darkHorses.first(where: { !seen.contains($0.id) && !seenTitles.contains($0.title) }) {
            let badge = (darkHorse.rating ?? 0) >= 7.8
                ? String(format: "本周口碑黑马 · ★ %.1f", darkHorse.rating ?? 0)
                : "本周口碑黑马"
            _ = add(darkHorse, badge: badge)
        }

        for (index, item) in popular.enumerated() where result.count < limit {
            if !seen.contains(item.id) {
                _ = add(item, badge: "全站热播 #\(index + 1)")
            }
        }

        for item in seasonPicks where result.count < limit {
            let badge: String
            if let rating = item.rating, rating >= 7.5 {
                badge = String(format: "本季口碑 · ★ %.1f", rating)
            } else {
                badge = "本季值得追"
            }
            _ = add(item, badge: badge)
        }

        for item in darkHorses where result.count < limit {
            _ = add(item, badge: "本周口碑黑马")
        }

        return Array(result.prefix(limit))
    }

    // MARK: - Wish List Alerts

    public static func buildWishAlerts(
        wishSubjects: [Subject],
        todayCalendarIDs: Set<String>,
        seasonStart: String,
        at date: Date = .now,
        limit: Int = 12
    ) -> [DiscoveryWishAlert] {
        var alerts: [DiscoveryWishAlert] = []
        let today = DiscoveryPolicy.day(date)

        for subject in wishSubjects {
            let air = subject.airDate ?? ""
            let isCurrentSeason = todayCalendarIDs.contains(subject.id) || (!air.isEmpty && air >= seasonStart && air <= today)
            if isCurrentSeason {
                alerts.append(DiscoveryWishAlert(subject: subject, kind: .airingThisSeason, badge: "本季开播中"))
                continue
            }
            if !air.isEmpty, air < seasonStart, subject.totalEpisodes > 0, subject.totalEpisodes <= 26 {
                let badge = subject.totalEpisodes <= 13
                    ? "已完结 · 全 \(subject.totalEpisodes) 话"
                    : "已完结 · \(subject.totalEpisodes) 话"
                alerts.append(DiscoveryWishAlert(subject: subject, kind: .completedReady, badge: badge))
                continue
            }
            if let rating = subject.rating, rating >= 7.8, subject.totalEpisodes > 0, subject.totalEpisodes <= 13 {
                alerts.append(DiscoveryWishAlert(
                    subject: subject,
                    kind: .highRatedShort,
                    badge: String(format: "高分短番 · ★ %.1f", rating)
                ))
            }
        }

        let sorted = alerts.sorted { lhs, rhs in
            func priority(_ kind: DiscoveryWishAlert.ReasonKind) -> Int {
                switch kind {
                case .airingThisSeason: 0
                case .completedReady: 1
                case .highRatedShort: 2
                }
            }
            let lp = priority(lhs.kind), rp = priority(rhs.kind)
            if lp != rp { return lp < rp }
            let lScore = lhs.subject.rating ?? 0
            let rScore = rhs.subject.rating ?? 0
            return lScore == rScore ? lhs.subject.id < rhs.subject.id : lScore > rScore
        }
        return Array(sorted.prefix(limit))
    }

    // MARK: - Schedule Strip

    public static func buildScheduleItems(
        days: [Int: [Subject]],
        followedIDs: Set<String>,
        times: [String: String],
        sortMinutes: [String: Int] = [:],
        now: Date = .now,
        limit: Int = 16
    ) -> (title: String, isPersonal: Bool, items: [DiscoveryScheduleItem]) {
        let cal = DiscoveryPolicy.calendar
        let todayWeekday = cal.component(.weekday, from: now)
        let tomorrowDate = cal.date(byAdding: .day, value: 1, to: now) ?? now
        let tomorrowWeekday = cal.component(.weekday, from: tomorrowDate)
        let components = cal.dateComponents([.hour, .minute], from: now)
        let nowMinutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)

        func parsedClockMinutes(_ clock: String) -> Int? {
            let trimmed = clock.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let token = trimmed.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? trimmed
            let parts = token.split(separator: ":")
            guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
                  (0...29).contains(hour), (0...59).contains(minute) else { return nil }
            return hour * 60 + minute
        }

        func resolvedTiming(for subject: Subject, isTomorrow: Bool) -> (clock: String, minutes: Int?) {
            let raw = (times[subject.id] ?? subject.broadcastTime)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let knownMinutes = sortMinutes[subject.id] ?? parsedClockMinutes(raw)
            guard let knownMinutes, !raw.isEmpty, raw != "时间未公布" else {
                return ("", nil)
            }
            if isTomorrow {
                let alreadyPrefixed = raw.contains(where: \.isWhitespace) || raw.hasPrefix("明")
                let label = alreadyPrefixed ? raw : "明 \(raw)"
                return (label, knownMinutes + 1440)
            }
            return (raw, knownMinutes)
        }

        let todaySubjects = days[todayWeekday] ?? []
        let tomorrowSubjects = days[tomorrowWeekday] ?? []
        let followedToday = todaySubjects.filter { followedIDs.contains($0.id) }
        let followedTomorrow = tomorrowSubjects.filter { followedIDs.contains($0.id) }

        let isPersonal = !followedToday.isEmpty || !followedTomorrow.isEmpty
        var combined: [(subject: Subject, isTomorrow: Bool, clock: String, minutes: Int?)] = []
        var seen = Set<String>()

        if isPersonal {
            for subject in followedToday where seen.insert(subject.id).inserted {
                let timing = resolvedTiming(for: subject, isTomorrow: false)
                combined.append((subject, false, timing.clock, timing.minutes))
            }
            for subject in followedTomorrow where seen.insert(subject.id).inserted {
                let timing = resolvedTiming(for: subject, isTomorrow: true)
                combined.append((subject, true, timing.clock, timing.minutes))
            }
        } else {
            for subject in todaySubjects where seen.insert(subject.id).inserted {
                let timing = resolvedTiming(for: subject, isTomorrow: false)
                combined.append((subject, false, timing.clock, timing.minutes))
            }
        }

        combined.sort { lhs, rhs in
            if lhs.isTomorrow != rhs.isTomorrow { return !lhs.isTomorrow }
            switch (lhs.minutes, rhs.minutes) {
            case let (l?, r?) where l != r: return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            default:
                let lWatch = lhs.subject.statistics?.watching ?? 0
                let rWatch = rhs.subject.statistics?.watching ?? 0
                if lWatch != rWatch { return lWatch > rWatch }
                return lhs.subject.id < rhs.subject.id
            }
        }

        // Only highlight a genuine upcoming today broadcast with a known clock time;
        // never fabricate a "next up" highlight for untimed or already-aired items.
        let nextIndex = combined.firstIndex { entry in
            guard !entry.isTomorrow, let mins = entry.minutes else { return false }
            return mins >= nowMinutes
        }

        let items = combined.prefix(limit).enumerated().map { index, entry in
            let isNext = index == nextIndex
            let isFollowed = followedIDs.contains(entry.subject.id)
            let status: String
            if entry.isTomorrow {
                status = "明日预告"
            } else if let mins = entry.minutes {
                status = mins < nowMinutes ? "今日已播" : (isNext ? "下一部将播" : "今晚待播")
            } else {
                status = isFollowed ? "在追 · 今日更新" : "今日更新"
            }
            return DiscoveryScheduleItem(
                subject: entry.subject,
                dayLabel: entry.isTomorrow ? "明天" : "今天",
                timeLabel: entry.clock,
                statusLabel: status,
                isNext: isNext,
                isFollowed: isFollowed
            )
        }
        return (isPersonal ? "追更时刻表" : "今日放送时刻", isPersonal, items)
    }

    // MARK: - Random Mystery Box

    public static func pickRandomBox(
        pool: [Subject],
        excluded: Set<String> = [],
        lastID: String? = nil
    ) -> DiscoveryRandomPick? {
        var seen = Set<String>()
        let unique = pool.filter { seen.insert($0.id).inserted }
        var candidates = unique.filter { !excluded.contains($0.id) && $0.id != lastID }
        if candidates.isEmpty {
            candidates = unique.filter { $0.id != lastID }
        }
        if candidates.isEmpty {
            candidates = unique
        }
        guard let picked = candidates.randomElement() else { return nil }
        var parts: [String] = []
        if let rating = picked.rating, rating > 0 {
            parts.append(String(format: "Bangumi ★ %.1f", rating))
        }
        if picked.totalEpisodes > 0 {
            parts.append("全 \(picked.totalEpisodes) 话")
        }
        if !picked.genres.isEmpty {
            parts.append(picked.genres.prefix(2).joined(separator: " / "))
        } else if picked.year > 0 {
            parts.append("\(picked.year) 年")
        }
        let reason = parts.isEmpty ? "Doki 发现页为你随机盲盒挑出" : parts.joined(separator: " · ")
        return DiscoveryRandomPick(subject: picked, reason: reason)
    }
}
