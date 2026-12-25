import Foundation

/// A history row assembled from the local playback journal plus whatever
/// Bangumi metadata is currently cached. The journal entry is authoritative for
/// position; `subject` and `episode` are optional because catalog caches can be
/// evicted. Every display string falls back to the snapshot stored in the
/// journal so a cold launch never loses the row.
public struct PlaybackHistoryItem: Identifiable, Hashable, Sendable {
    public let entry: PlaybackPosition
    public let subject: Subject?
    public let episode: Episode?
    /// Merged watched state: local pending intent wins, then fresh remote
    /// state, then the local position-derived state.
    public let watched: Bool
    /// True when the watched state is a local intent that has not reached
    /// Bangumi yet.
    public let watchedPending: Bool
    /// Collection badge text. `nil` means the subject was merely played and is
    /// not in the account's collection, so showing the catalog default
    /// (usually "想看") would be wrong.
    public let collectionTitle: String?

    public init(
        entry: PlaybackPosition,
        subject: Subject?,
        episode: Episode?,
        watched: Bool,
        watchedPending: Bool = false,
        collectionTitle: String? = nil
    ) {
        self.entry = entry
        self.subject = subject
        self.episode = episode
        self.watched = watched
        self.watchedPending = watchedPending
        self.collectionTitle = collectionTitle
    }

    public var id: String { entry.episodeID }

    public var title: String {
        let snapshot = entry.subjectTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let title = subject?.title, !title.isEmpty { return title }
        return snapshot.isEmpty ? "未知条目" : snapshot
    }

    public var episodeSort: Double? {
        if let episode { return EpisodeDisplayFormatter.effectiveSort(for: episode) }
        if let sort = entry.episodeSort, sort.isFinite, sort >= 0 { return sort }
        return entry.episodeNumber.map(Double.init)
    }

    public var episodeNumber: Int? {
        if let sort = episodeSort, sort.isFinite, sort >= 0 {
            return Int(sort.rounded())
        }
        return episode?.number ?? entry.episodeNumber
    }

    public var episodeTitle: String? {
        if let title = episode?.title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return title
        }
        guard let title = entry.episodeTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return nil
        }
        return title
    }

    public var posterURL: URL? { subject?.posterURL ?? entry.posterURL }

    public var fraction: Double { entry.fraction }

    /// A finished or manually watched episode stays in the journal so the
    /// history row and the watched badge survive, but it is not resumed.
    public var isResumable: Bool {
        entry.positionSeconds > 0 && !entry.isNearEnd && !watched
    }

    public var resumePosition: Double {
        PlaybackProgressPolicy.resumePosition(
            position: entry.positionSeconds,
            duration: entry.durationSeconds
        )
    }

    public var episodeLine: String {
        guard let sort = episodeSort else {
            return episodeTitle ?? "章节"
        }
        return EpisodeDisplayFormatter.fullLine(
            sort: sort,
            title: episodeTitle,
            ordinal: episode?.number,
            isMovie: EpisodeDisplayFormatter.isMovieSubject(subject)
        )
    }

    public var progressText: String {
        if watched {
            return watchedPending ? "已看 · 待同步 Bangumi" : "已看"
        }
        if entry.isNearEnd {
            return "已看完 · 未同步"
        }
        if entry.positionSeconds <= 0 {
            return "未开始"
        }
        return "看到 " + PlaybackProgressPolicy.displayTime(entry.positionSeconds)
            + " / " + PlaybackProgressPolicy.displayTime(entry.durationSeconds)
    }

    public var accessibilityLabel: String {
        [title, episodeLine, progressText, collectionTitle].compactMap { value in
            guard let value, !value.isEmpty else { return nil }
            return value
        }.joined(separator: "，")
    }
}

/// The action a history row offers by default. It always targets the row's own
/// episode: a finished or near-end row never silently switches to the next
/// episode, and "next episode" stays an explicit, separate menu action.
public extension PlaybackHistoryItem {
    enum PrimaryAction: Equatable, Sendable {
        case resume(Double)
        case restart
        case rewatch

        public var startSeconds: Double {
            switch self {
            case .resume(let position): position
            case .restart, .rewatch: 0
            }
        }
    }

    var primaryAction: PrimaryAction {
        if isResumable { return .resume(resumePosition) }
        if watched || entry.isNearEnd { return .rewatch }
        return .restart
    }

    var primaryActionTitle: String {
        switch primaryAction {
        case .resume: "继续播放"
        case .restart: "从头播放"
        case .rewatch: "重看本集"
        }
    }

    /// The row's own episode id. A snapshot survives a pruned catalog, so the
    /// caller can still resolve the exact chapter it is about to play.
    var ownEpisodeID: String { entry.episodeID }
}

public enum PlaybackHistoryNavigation {
    /// A reliable next chapter for an explicit "播放下一话" action.
    ///
    /// Only the same subject, the next continuous main-episode number and a
    /// strictly later sort qualify. Gaps, specials and unknown numbering keep
    /// the action hidden instead of guessing a different chapter.
    public static func nextEpisode(
        after item: PlaybackHistoryItem,
        in episodes: [Episode]
    ) -> Episode? {
        let current = item.episode ?? episodes.first { $0.id == item.entry.episodeID }
        guard let current, current.number > 0 else { return nil }
        let ordered = episodes
            .filter { $0.subjectID == current.subjectID && $0.sort > current.sort }
            .sorted { $0.sort < $1.sort }
        guard let next = ordered.first else { return nil }
        guard next.id != current.id, next.number == current.number + 1 else { return nil }
        return next
    }
}

/// A per-subject merged playback history entry built from one or more
/// per-episode `PlaybackHistoryItem` records (ordered newest-first).
///
/// The group represents the show using its `latest` watched episode while
/// keeping all recorded episodes in `episodes` so callers can reveal, rewatch,
/// or delete older chapters without duplicating the show on the main timeline.
public struct PlaybackHistoryGroup: Identifiable, Hashable, Sendable {
    public let subjectID: String
    /// All recorded episodes for this subject, ordered newest-first. Always non-empty.
    public let episodes: [PlaybackHistoryItem]

    public init?(episodes: [PlaybackHistoryItem]) {
        guard let first = episodes.first else { return nil }
        self.subjectID = first.entry.subjectID
        self.episodes = episodes
    }

    public var id: String { subjectID }
    public var latest: PlaybackHistoryItem { episodes[0] }
    public var olderEpisodes: [PlaybackHistoryItem] {
        episodes.count > 1 ? Array(episodes.dropFirst()) : []
    }
    public var episodeCount: Int { episodes.count }
    public var hasMultipleEpisodes: Bool { episodes.count > 1 }
    public var title: String { latest.title }
    public var updatedAt: Date { latest.entry.updatedAt }
    public var isResumable: Bool { latest.isResumable }
    public var isWatchedOrNearEnd: Bool { latest.watched || latest.entry.isNearEnd }

    /// Compact summary badge when a show has more than one recorded episode.
    public var recordCountText: String? {
        guard episodes.count > 1 else { return nil }
        return "共 \(episodes.count) 话"
    }

    public var accessibilityLabel: String {
        guard hasMultipleEpisodes else { return latest.accessibilityLabel }
        return "\(latest.accessibilityLabel)，共 \(episodeCount) 话记录"
    }
}

public enum PlaybackHistoryGrouping {
    /// Merge per-episode history rows globally by `subjectID`, preserving the
    /// newest-first order of both subjects and episodes within each subject.
    public static func mergeBySubject(_ items: [PlaybackHistoryItem]) -> [PlaybackHistoryGroup] {
        var subjectOrder: [String] = []
        var buckets: [String: [PlaybackHistoryItem]] = [:]
        for item in items {
            let subjectID = item.entry.subjectID
            if buckets[subjectID] == nil {
                subjectOrder.append(subjectID)
            }
            buckets[subjectID, default: []].append(item)
        }
        return subjectOrder.compactMap { subjectID in
            guard let episodes = buckets[subjectID] else { return nil }
            return PlaybackHistoryGroup(episodes: episodes)
        }
    }

    /// Group rows by calendar day for the history page. The first group is
    /// today, then yesterday, then the date. The input order is preserved.
    public static func days(
        _ items: [PlaybackHistoryItem],
        calendar: Calendar = .current,
        now: Date = .now
    ) -> [(day: Date, title: String, items: [PlaybackHistoryItem])] {
        groupByDay(items, date: { $0.entry.updatedAt }, calendar: calendar, now: now)
    }

    /// Group merged per-subject history rows by the calendar day of each show's
    /// latest watched episode. Input order is preserved.
    public static func days(
        _ groups: [PlaybackHistoryGroup],
        calendar: Calendar = .current,
        now: Date = .now
    ) -> [(day: Date, title: String, items: [PlaybackHistoryGroup])] {
        groupByDay(groups, date: \.updatedAt, calendar: calendar, now: now)
    }

    private static func groupByDay<Element>(
        _ elements: [Element],
        date: (Element) -> Date,
        calendar: Calendar,
        now: Date
    ) -> [(day: Date, title: String, items: [Element])] {
        var order: [Date] = []
        var grouped: [Date: [Element]] = [:]
        for element in elements {
            let day = calendar.startOfDay(for: date(element))
            if grouped[day] == nil { order.append(day) }
            grouped[day, default: []].append(element)
        }
        return order.map { day in
            let title: String
            if calendar.isDate(day, inSameDayAs: now) {
                title = "今天"
            } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)),
                      calendar.isDate(day, inSameDayAs: yesterday) {
                title = "昨天"
            } else {
                let formatter = DateFormatter()
                formatter.calendar = calendar
                formatter.locale = Locale(identifier: "zh_CN")
                formatter.dateFormat = calendar.component(.year, from: day) == calendar.component(.year, from: now)
                    ? "M月d日" : "yyyy年M月d日"
                title = formatter.string(from: day)
            }
            return (day, title, grouped[day] ?? [])
        }
    }
}
