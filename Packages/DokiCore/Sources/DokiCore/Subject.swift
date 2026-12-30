import Foundation

/// A Bangumi-shaped subject used by the TV client.
///
/// `bgmSubjectId` is the stable metadata identity. `id` is Doki's local fixture
/// identity for this prototype and is deliberately not a TMDB or provider id.
public struct Subject: Identifiable, Hashable, Codable, Sendable {
    public enum FollowState: String, Codable, CaseIterable, Sendable {
        case watching
        case planned
        case completed
        case paused
        case dropped

        public var title: String {
            switch self {
            case .watching: "在看"
            case .planned: "想看"
            case .completed: "已看"
            case .paused: "已搁置"
            case .dropped: "已抛弃"
            }
        }
    }

    public enum UpdateState: String, Codable, Sendable {
        case available
        case scheduled
        case unavailable

        public var title: String {
            switch self {
            case .available: "已可播"
            case .scheduled: "计划放送"
            case .unavailable: "暂无资源"
            }
        }
    }

    public let id: String
    public let bgmSubjectId: Int
    public let title: String
    public let originalTitle: String
    /// Additional names from Bangumi's infobox. Identity only; the user-editable
    /// search names stay separate.
    public var aliases: [String]?
    public let tagline: String
    public let synopsis: String
    public let year: Int
    public let season: String
    public let genres: [String]
    public let posterAsset: String?
    public let backdropAsset: String?
    public var posterURL: URL?
    /// Lightweight 600px-class Bangumi cover URL (`/r/600/pic/cover/l/...`) for sharp 4K & 1080p cards
    /// (adapted down to `/r/400/` on 1x displays in `ArtworkLoader`).
    public var cardPosterURL: URL?
    public var backdropURL: URL?
    /// A text-free poster for the Bangumi entry's confirmed TMDB season or film.
    public var heroPortraitURL: URL?
    /// A text-free portrait resolved for this subject's own season by the
    /// iPhone detail page. Persisted so the second visit never waits for the
    /// season/show image lookup; the home hero keeps `heroPortraitURL`.
    public var detailPortraitURL: URL? = nil
    /// Detail-page wide key art. TMDB backdrops use the `original` rendition;
    /// `detailWideSource` records whether the hero is a backdrop or a
    /// poster-led stage, so the next launch can paint before the network.
    public var detailWideURL: URL? = nil
    public var detailWideSource: String? = nil
    /// The TMDB season this hero was resolved for. Nil means the show as a
    /// whole. Persisted so a second visit can pick the same season's poster.
    public var detailHeroSeason: Int? = nil
    public var detailHeroVersion: Int? = nil
    public var preferredCardPosterURL: URL? {
        CatalogSubject.upgradedCardCoverURL(cardPosterURL, width: 600)
            ?? CatalogSubject.upgradedCardCoverURL(posterURL, width: 600)
    }
    /// Largest available cover (`/pic/cover/l/…`) for full-bleed hero banners.
    /// Card shelves stay on the lighter `/r/600/` rendition; the hero must not
    /// upscale a 600px thumbnail across a 402pt @3x screen.
    public var preferredHeroPosterURL: URL? {
        CatalogSubject.originalCoverURL(posterURL)
            ?? CatalogSubject.originalCoverURL(cardPosterURL)
            ?? posterURL
            ?? preferredCardPosterURL
    }
    public var titleLogoURL: URL?
    public var titleLogoAspect: Double?
    public var statistics: SubjectStatistics?
    public let airDate: String?
    public struct TMDBIdentity: Hashable, Sendable {
        public let mediaType: String
        public let mediaID: Int

        public init(mediaType: String, mediaID: Int) {
            self.mediaType = mediaType
            self.mediaID = mediaID
        }
    }

    public static func parseTMDBID(_ subjectID: String) -> TMDBIdentity? {
        if subjectID.hasPrefix("tmdb-tv-"),
           let id = Int(subjectID.dropFirst("tmdb-tv-".count)), id > 0 {
            return TMDBIdentity(mediaType: "tv", mediaID: id)
        }
        if subjectID.hasPrefix("tmdb-movie-"),
           let id = Int(subjectID.dropFirst("tmdb-movie-".count)), id > 0 {
            return TMDBIdentity(mediaType: "movie", mediaID: id)
        }
        return nil
    }

    public static func isCatalogSubjectID(_ subjectID: String) -> Bool {
        subjectID.hasPrefix("bgm-")
            || subjectID.hasPrefix("tmdb-tv-")
            || subjectID.hasPrefix("tmdb-movie-")
            || subjectID.hasPrefix("direct-")
    }

    public var tmdbIdentity: TMDBIdentity? { Self.parseTMDBID(id) }
    public var isDirectSourceOnly: Bool { id.hasPrefix("direct-") }
    public var isBangumiBacked: Bool { id.hasPrefix("bgm-") && bgmSubjectId > 0 }
    public var isRealCatalog: Bool { Self.isCatalogSubjectID(id) }
    public let accentHex: String
    public let rating: Double?
    public let totalEpisodes: Int
    /// Bangumi's explicitly declared main episode count (`eps` from `/v0/subjects/{id}`):
    /// `> 0` means a confirmed finite episode count; `0` means Bangumi explicitly marks
    /// the total count as unknown/ongoing; `nil` means `/v0/subjects/{id}` has not yet
    /// been fetched (e.g. sparse `/calendar` payload or legacy cache).
    public var declaredTotalEpisodes: Int? = nil
    /// Calendar weekday, 1 = Sunday ... 7 = Saturday.
    public let weekday: Int
    public let broadcastTime: String
    public var followState: FollowState
    public var updateState: UpdateState
    public let isSeasonPick: Bool

    public var allNames: [String] {
        var seen = Set<String>()
        return ([title, originalTitle] + (aliases ?? []))
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .filter { seen.insert($0.lowercased()).inserted }
    }

    /// A short season marker read from the reported titles. It only states what
    /// Bangumi already wrote (第二季 / 第2期 / Season 2); no inferred numbering.
    public var seasonBadge: String? {
        Self.seasonBadge(in: title) ?? Self.seasonBadge(in: originalTitle)
            ?? (aliases ?? []).lazy.compactMap { Self.seasonBadge(in: $0) }.first
    }

    /// Whether Bangumi reports a film platform (剧场版 / 映画 / 电影 / Movie).
    public var isFilm: Bool { Self.isFilmPlatform(season) }

    public static func isFilmPlatform(_ platform: String) -> Bool {
        let markers = ["剧场版", "映画", "Movie", "电影", "动画电影"]
        return markers.contains { platform.localizedCaseInsensitiveContains($0) }
    }

    static func seasonBadge(in text: String) -> String? {
        if text.contains("最终季") || text.contains("最終季") { return "最终季" }
        func captured(_ pattern: String) -> Int? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
            let range = NSRange(text.startIndex..., in: text)
            guard let match = regex.firstMatch(in: text, range: range),
                  match.numberOfRanges > 1,
                  let valueRange = Range(match.range(at: 1), in: text) else { return nil }
            return Self.seasonNumber(String(text[valueRange]))
        }
        if let number = captured(#"第\s*([0-9]+|[一二三四五六七八九十两]+)\s*[季期]"#) { return "第 \(number) 季" }
        if let number = captured(#"\bseason\s*([0-9]+)\b"#) { return "第 \(number) 季" }
        if let number = captured(#"\b([0-9]+)(?:st|nd|rd|th)\s*season\b"#) { return "第 \(number) 季" }
        if let number = captured(#"([0-9]+)\s*期"#) { return "第 \(number) 季" }
        return nil
    }

    private static func seasonNumber(_ value: String) -> Int? {
        if let number = Int(value) { return (1...99).contains(number) ? number : nil }
        let digits: [Character: Int] = [
            "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5,
            "六": 6, "七": 7, "八": 8, "九": 9, "十": 10
        ]
        if value == "十" { return 10 }
        if let ten = value.firstIndex(of: "十") {
            let tens = value[..<ten].last.flatMap { digits[$0] } ?? 1
            let ones = value[value.index(after: ten)...].first.flatMap { digits[$0] } ?? 0
            let number = tens * 10 + ones
            return (1...99).contains(number) ? number : nil
        }
        if value.count == 1, let first = value.first, let number = digits[first] { return number }
        return nil
    }

    /// Only reported Bangumi values. Unknown fields never become estimates or
    /// the editorial shelf's threshold range in a subject's presentation.
    public var catalogFacts: String? {
        guard isRealCatalog, let statistics else { return nil }
        var facts: [String] = []
        if let count = statistics.ratingCount, count >= 0 { facts.append("\(count.formatted()) 人评分") }
        if let rank = statistics.rank, rank > 0 { facts.append("Bangumi 第 \(rank.formatted()) 名") }
        else if let watching = statistics.watching, watching >= 0 { facts.append("\(watching.formatted()) 人在看") }
        return facts.isEmpty ? nil : facts.joined(separator: " · ")
    }

    public init(
        id: String,
        bgmSubjectId: Int,
        title: String,
        originalTitle: String,
        tagline: String,
        synopsis: String,
        year: Int,
        season: String,
        genres: [String],
        posterAsset: String?,
        backdropAsset: String?,
        accentHex: String,
        rating: Double?,
        totalEpisodes: Int,
        weekday: Int,
        broadcastTime: String,
        followState: FollowState,
        updateState: UpdateState,
        isSeasonPick: Bool,
        posterURL: URL? = nil,
        cardPosterURL: URL? = nil,
        backdropURL: URL? = nil,
        airDate: String? = nil,
        titleLogoURL: URL? = nil,
        titleLogoAspect: Double? = nil,
        aliases: [String]? = nil,
        declaredTotalEpisodes: Int? = nil
    ) {
        self.titleLogoURL = titleLogoURL
        self.titleLogoAspect = titleLogoAspect
        self.posterURL = posterURL
        self.cardPosterURL = cardPosterURL
        self.backdropURL = backdropURL
        self.airDate = airDate
        self.id = id
        self.bgmSubjectId = bgmSubjectId
        self.title = title
        self.originalTitle = originalTitle
        self.aliases = aliases
        self.tagline = tagline
        self.synopsis = synopsis
        self.year = year
        self.season = season
        self.genres = genres
        self.posterAsset = posterAsset
        self.backdropAsset = backdropAsset
        self.accentHex = accentHex
        self.rating = rating
        self.totalEpisodes = totalEpisodes
        self.declaredTotalEpisodes = declaredTotalEpisodes
        self.weekday = weekday
        self.broadcastTime = broadcastTime
        self.followState = followState
        self.updateState = updateState
        self.isSeasonPick = isSeasonPick
    }
}

public struct Episode: Identifiable, Hashable, Codable, Sendable {
    public enum Availability: String, Codable, Sendable {
        case available
        case scheduled
        case unavailable

        public var title: String {
            switch self {
            case .available: "已可播"
            case .scheduled: "计划放送"
            case .unavailable: "不可用"
            }
        }
    }

    public let id: String
    public let bgmEpisodeId: Int
    public let subjectID: String
    public let number: Int
    public let sort: Double
    public let title: String
    public let synopsis: String
    public let durationSeconds: Double
    public let airDate: Date?
    public let availability: Availability
    /// True for synthesized emergency episodes when Bangumi metadata is unreachable.
    /// Provisional episodes may play via online sources and record local progress,
    /// but must never be pushed to Bangumi's remote write queue until reconciled.
    public let isProvisional: Bool

    public init(
        id: String,
        bgmEpisodeId: Int,
        subjectID: String,
        number: Int,
        sort: Double,
        title: String,
        synopsis: String,
        durationSeconds: Double,
        airDate: Date?,
        availability: Availability,
        isProvisional: Bool = false
    ) {
        self.id = id
        self.bgmEpisodeId = bgmEpisodeId
        self.subjectID = subjectID
        self.number = number
        self.sort = sort
        self.title = title
        self.synopsis = synopsis
        self.durationSeconds = durationSeconds
        self.airDate = airDate
        self.availability = availability
        self.isProvisional = isProvisional
    }

    private enum CodingKeys: String, CodingKey {
        case id, bgmEpisodeId, subjectID, number, sort, title, synopsis, durationSeconds, airDate, availability, isProvisional
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        bgmEpisodeId = try c.decode(Int.self, forKey: .bgmEpisodeId)
        subjectID = try c.decode(String.self, forKey: .subjectID)
        number = try c.decode(Int.self, forKey: .number)
        sort = try c.decode(Double.self, forKey: .sort)
        title = try c.decode(String.self, forKey: .title)
        synopsis = try c.decode(String.self, forKey: .synopsis)
        durationSeconds = try c.decode(Double.self, forKey: .durationSeconds)
        airDate = try c.decodeIfPresent(Date.self, forKey: .airDate)
        availability = try c.decode(Availability.self, forKey: .availability)
        isProvisional = try c.decodeIfPresent(Bool.self, forKey: .isProvisional) ?? false
    }

    /// Synthesizes an emergency playable episode when Bangumi `/v0/episodes` is unreachable.
    public static func provisional(
        subjectID: String,
        number: Int,
        sort: Double? = nil,
        title: String? = nil,
        synopsis: String = "",
        durationSeconds: Double = 1440,
        airDate: Date? = nil,
        availability: Availability = .available
    ) -> Episode {
        let resolvedSort = sort ?? Double(max(1, number))
        let sortToken = resolvedSort.rounded() == resolvedSort
            ? String(Int(resolvedSort))
            : String(format: "%.1f", resolvedSort)
        return Episode(
            id: "provisional-\(subjectID)-sort-\(sortToken)",
            bgmEpisodeId: 0,
            subjectID: subjectID,
            number: max(1, number),
            sort: resolvedSort,
            title: title ?? "",
            synopsis: synopsis,
            durationSeconds: durationSeconds > 0 ? durationSeconds : 1440,
            airDate: airDate,
            availability: availability,
            isProvisional: true
        )
    }
}

public struct AiringEntry: Identifiable, Hashable, Sendable {
    public var id: String { "\(subject.id)-\(episode.id)" }

    public let subject: Subject
    public let episode: Episode
    public let airDate: Date
    public let availability: Episode.Availability

    public init(
        subject: Subject,
        episode: Episode,
        airDate: Date,
        availability: Episode.Availability
    ) {
        self.subject = subject
        self.episode = episode
        self.airDate = airDate
        self.availability = availability
    }
}

public struct ContinueWatchingItem: Identifiable, Hashable, Sendable {
    public var id: String { episode.id }

    public let subject: Subject
    public let episode: Episode
    public let positionSeconds: Double
    /// The duration of the media this device actually played. The playback
    /// journal records AVPlayer's real duration; Bangumi's episode duration is
    /// nullable, can be stale in a cached catalog, and may describe a different
    /// cut. Every card uses this value for its bar and remaining-time text.
    public let durationSeconds: Double
    public let updatedAt: Date
    public let isNextEpisode: Bool
    /// True when the user is actively rewatching a completed work.
    public let isRewatch: Bool
    /// True when this promoted next episode aired after the user's previous
    /// watch checkpoint (within the recent simulcast window).
    public let isNewEpisode: Bool

    public init(
        subject: Subject,
        episode: Episode,
        positionSeconds: Double,
        durationSeconds: Double,
        updatedAt: Date,
        isNextEpisode: Bool = false,
        isRewatch: Bool = false,
        isNewEpisode: Bool = false
    ) {
        self.subject = subject
        self.episode = episode
        self.positionSeconds = positionSeconds
        self.durationSeconds = durationSeconds
        self.updatedAt = updatedAt
        self.isNextEpisode = isNextEpisode
        self.isRewatch = isRewatch
        self.isNewEpisode = isNewEpisode
    }

    public static func episodeLine(number: Int, title: String) -> String {
        EpisodeDisplayFormatter.fullLine(sort: Double(number), title: title)
    }

    public static func episodeLine(sort: Double, title: String, ordinal: Int? = nil, isMovie: Bool = false) -> String {
        EpisodeDisplayFormatter.fullLine(sort: sort, title: title, ordinal: ordinal, isMovie: isMovie)
    }

    /// Short status pill shown on cards that are not standard mid-episode resumes.
    public var statusBadge: String? {
        if isNewEpisode { return "新剧集" }
        if isRewatch && isNextEpisode { return "重温 · 下一集" }
        if isRewatch { return "重温" }
        if isNextEpisode { return "下一集" }
        return nil
    }

    /// Clean episode title without state prefix (used when a card renders a
    /// dedicated status badge so the prefix is not repeated).
    public var rawEpisodeLine: String {
        EpisodeDisplayFormatter.fullLine(
            for: episode,
            ordinal: episode.number,
            isMovie: EpisodeDisplayFormatter.isMovieSubject(subject)
        )
    }

    public var episodeLine: String {
        let line = rawEpisodeLine
        if isNewEpisode { return "新剧集 · \(line)" }
        if isRewatch { return "重温 · \(line)" }
        if isNextEpisode { return "下一集 · \(line)" }
        return line
    }

    public var playTitle: String {
        if isNextEpisode { return isRewatch ? "继续重温" : "播放下一集" }
        if isRewatch { return "继续重温" }
        return "继续播放"
    }

    public var fraction: Double {
        PlaybackProgressPolicy.fraction(
            position: positionSeconds,
            duration: durationSeconds
        )
    }

    /// Single source of truth across macOS, iOS, tvOS, and MenuBar: next-episode
    /// promotions and zero-progress items never draw an empty progress bar track.
    public var showsProgressBar: Bool {
        !isNextEpisode && durationSeconds.isFinite && durationSeconds > 0 && fraction > 0
    }

    /// One shared presentation state for tvOS, iPhone and Mac:
    /// "剩 N 分钟" / "剩不到 1 分钟" / "已看 N 秒" / "已看 N 分钟" / nil.
    public var remainingText: String? {
        guard !isNextEpisode, positionSeconds.isFinite, positionSeconds > 0 else { return nil }
        guard durationSeconds.isFinite, durationSeconds > 0 else {
            return "已看 \(max(1, Int(positionSeconds / 60))) 分钟"
        }
        let remaining = max(0, durationSeconds - positionSeconds)
        if remaining < 60 { return "剩不到 1 分钟" }
        if positionSeconds > 0, positionSeconds < 60, durationSeconds >= 120 {
            return "已看 \(max(1, Int(positionSeconds.rounded()))) 秒"
        }
        let remainingMinutes = max(1, Int((remaining / 60).rounded()))
        return "剩 \(remainingMinutes) 分钟"
    }

    /// VoiceOver must never announce "已观看 0%" for an item whose duration is
    /// unknown but whose position is known.
    public var accessibilityProgressValue: String {
        if isNewEpisode { return "新剧集" }
        if isNextEpisode { return isRewatch ? "重温下一集" : "下一集" }
        guard durationSeconds.isFinite, durationSeconds > 0 else {
            guard positionSeconds.isFinite, positionSeconds > 0 else { return "已观看 0%" }
            return "已看 \(max(1, Int(positionSeconds / 60))) 分钟"
        }
        let percent = Int((fraction * 100).rounded())
        if let remainingText {
            return "已观看 \(percent)%，\(remainingText)"
        }
        return "已观看 \(percent)%"
    }
}

public enum SourceProviderStatus: String, Codable, Sendable {
    case verified
    case needsVerification
    case disabled
    case unavailable

    public var title: String {
        switch self {
        case .verified: "已验证"
        case .needsVerification: "待验证"
        case .disabled: "已禁用"
        case .unavailable: "不可用"
        }
    }
}

/// A provider entry shown in source settings.
///
/// All current entries are self-made demo rows. `isDemoOnly` prevents the
/// prototype from claiming that a provider rule was actually executed.
public struct SourceProvider: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let detail: String
    public let qualityLabel: String
    public let status: SourceProviderStatus
    public let requiresRelay: Bool
    public let isDemoOnly: Bool
    public let compatibilityNote: String

    public init(
        id: String,
        name: String,
        detail: String,
        qualityLabel: String,
        status: SourceProviderStatus,
        requiresRelay: Bool,
        isDemoOnly: Bool,
        compatibilityNote: String
    ) {
        self.id = id
        self.name = name
        self.detail = detail
        self.qualityLabel = qualityLabel
        self.status = status
        self.requiresRelay = requiresRelay
        self.isDemoOnly = isDemoOnly
        self.compatibilityNote = compatibilityNote
    }
}

public enum DemoSources {
    public static let all: [SourceProvider] = [
        SourceProvider(
            id: "demo-aster",
            name: "Aster",
            detail: "示例线路 · 1080p",
            qualityLabel: "1080p",
            status: .needsVerification,
            requiresRelay: true,
            isDemoOnly: true,
            compatibilityNote: "自造 UI 数据；未执行 online.json 规则，真实解析待 SRC-001。"
        ),
        SourceProvider(
            id: "demo-kite",
            name: "Kite",
            detail: "示例线路 · 720p",
            qualityLabel: "720p",
            status: .needsVerification,
            requiresRelay: true,
            isDemoOnly: true,
            compatibilityNote: "自造 UI 数据；仅用于验证换源与恢复交互。"
        ),
        SourceProvider(
            id: "demo-legacy",
            name: "Legacy Rule",
            detail: "未知工厂 v1",
            qualityLabel: "—",
            status: .disabled,
            requiresRelay: false,
            isDemoOnly: true,
            compatibilityNote: "不兼容的规则格式示例，默认禁用并保留原因。"
        )
    ]
}

public struct SubjectStatistics: Codable, Hashable, Sendable {
    public let rank: Int?
    public let ratingCount: Int?
    public let distribution: [String: Int]
    public let watching: Int?
    public let wish: Int?
    public let collected: Int?
    public init(rank: Int?, ratingCount: Int?, distribution: [String: Int], watching: Int?, wish: Int?, collected: Int?) {
        self.rank = rank; self.ratingCount = ratingCount; self.distribution = distribution
        self.watching = watching; self.wish = wish; self.collected = collected
    }
}
