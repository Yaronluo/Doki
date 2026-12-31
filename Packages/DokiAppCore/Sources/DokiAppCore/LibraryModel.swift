import Foundation
import DokiCore

// MARK: - Library presentation model

/// One followed subject plus the episode/progress facts the wall can show
/// without opening the detail page. Missing facts stay nil: the UI degrades to
/// a shorter line instead of guessing a watched count.
public struct LibraryEntry: Identifiable, Hashable, Sendable {
    public let subject: Subject
    public let follow: Subject.FollowState
    public let latest: PlaybackPosition?
    /// Newest activity relevant to sorting: local playback, Bangumi collection
    /// update, or a local follow/watch change.
    public let activityAt: Date
    public let resumeEpisode: Episode?
    public let nextEpisode: Episode?
    public let totalEpisodes: Int?
    public let watchedCount: Int?
    public let isToday: Bool

    public var id: String { subject.id }
    public var cardFocusID: String { LibraryFocus.posterID(subject.id) }

    /// A checkpoint within the last five seconds is not a resume.
    public var resumeFraction: Double? {
        guard let latest, latest.positionSeconds > 1, !latest.isNearEnd else { return nil }
        return latest.fraction
    }

    /// The episode a "看到第 N 话" line may name. It must come from a real
    /// local checkpoint; a next-episode suggestion is not viewing history.
    public var resumeEpisodeDisplay: Episode? {
        guard resumeFraction != nil else { return nil }
        return resumeEpisode
    }

    /// Short, reliable fact shown under the poster title. The collection state
    /// (completed), the per-episode watched states and the local seconds are
    /// separate sources; a completed work never falls back to "第 1 话" or an
    /// invented "已看 0 / 12".
    public var statusLine: String? {
        switch follow {
        case .completed:
            // The card already shows a completed mark. Only add the count of
            // episodes the catalogue actually reports.
            guard let totalEpisodes, totalEpisodes > 0 else { return "已看完" }
            return "已看完 · 全 \(totalEpisodes) 话"
        case .watching:
            if let episode = resumeEpisodeDisplay {
                return "看到第 \(episode.number) 话"
            }
            if let next = nextEpisode {
                return "下一话 第 \(next.number) 话"
            }
            if let watchedCount, watchedCount > 0, let totalEpisodes, totalEpisodes > 0 {
                return "已看 \(watchedCount) / \(totalEpisodes) 话"
            }
            return "在看"
        case .paused, .dropped:
            let prefix = follow == .dropped ? "已抛弃" : "搁置"
            if let episode = resumeEpisodeDisplay {
                return "\(prefix) · 看到第 \(episode.number) 话"
            }
            if let watchedCount, watchedCount > 0, let totalEpisodes, totalEpisodes > 0 {
                return "\(prefix) · 已看 \(watchedCount) / \(totalEpisodes) 话"
            }
            return follow == .dropped ? "已抛弃" : "已搁置"
        case .planned:
            if let episode = resumeEpisodeDisplay {
                return "想看 · 看到第 \(episode.number) 话"
            }
            return "想看"
        }
    }

    /// Whether the poster should draw the completed corner mark. On mixed
    /// walls (全部 / 今日) a full badge on every finished show is noise; those
    /// walls keep the quieter status line instead.
    public func showsCompletedBadge(in filter: LibraryFilter) -> Bool {
        follow == .completed && (filter == .completed || filter == .watching)
    }

    /// Quiet "今日" mark when the work airs today but the user is not already
    /// browsing that category.
    public func showsTodayBadge(in filter: LibraryFilter) -> Bool {
        isToday && filter != .today
    }

    /// One-line spoken description used by the wall cell.
    public var accessibilityLine: String {
        var parts = [subject.title, follow.title]
        if let statusLine { parts.append(statusLine) }
        if isToday { parts.append("今日放送") }
        return parts.joined(separator: "，")
    }

    /// Menu offered for this card. Starting an episode from the top is an
    /// explicit action and is labelled as a rewatch for completed works.
    public var playCommandTitle: String {
        if follow == .completed { return "重温第 1 话" }
        if resumeFraction != nil { return "继续播放" }
        return "从第 1 话开始"
    }

    /// A completed work without an explicit rewatch must not autoplay from
    /// episode one. The menu action stays available, the default does not.
    public var wantsExplicitStart: Bool {
        follow == .completed && resumeFraction == nil
    }

    /// Stable revision for TVWallCell so a focused cell only rebuilds when the
    /// visible facts actually change. The title is part of the identity: a
    /// metadata refresh with the same progress must not leave stale text.
    public var revisionKey: String {
        let fraction = latest.map { Int(($0.fraction * 100).rounded()) } ?? -1
        return [
            subject.id, subject.title, subject.preferredCardPosterURL?.absoluteString ?? "-",
            follow.rawValue, isToday ? "1" : "0",
            resumeEpisodeDisplay?.id ?? "-", watchedCount.map(String.init) ?? "-",
            totalEpisodes.map(String.init) ?? "-", String(fraction),
        ].joined(separator: "|")
    }
}

public enum LibraryFocus {
    /// Card IDs start with `library-`; only real subjects carry the
    /// `library-<subjectID>` shape. Filters, empty actions and page rows keep
    /// their own prefixes.
    public static func subjectID(from id: String) -> String? {
        guard id.hasPrefix("library-"), !id.hasPrefix("library-filter-"),
              id != "library-empty", id != "library-empty-action",
              id != sortID, id != trackingID, !id.hasPrefix("library-head") else { return nil }
        return String(id.dropFirst("library-".count))
    }

    public static func posterID(_ subjectID: String) -> String { "library-\(subjectID)" }
    public static func filterID(_ filter: LibraryFilter) -> String { "library-filter-\(filter.rawValue)" }
    public static let sortID = "library-sort"
    public static let trackingID = "library-progress-toggle"
}

// MARK: - Derivation

@MainActor
public extension AppModel {
    /// Category list ordered by the chosen sort. 「最近活动」 uses the newest of
    /// local playback progress, Bangumi collection `updated_at`, and local
    /// follow/watch changes across every category; ties prefer today's
    /// broadcasts then title.
    func libraryEntries(filter: LibraryFilter? = nil, sort: LibrarySort? = nil) -> [LibraryEntry] {
        let activeFilter = filter ?? libraryFilter
        let activeSort = sort ?? librarySort
        let subjects = filteredSubjects(for: activeFilter)
        let today = todayFollowedSubjectIDs
        let entries = subjects.map { subject -> LibraryEntry in
            let episodes = episodes(for: subject)
            let latest = latestPosition(for: subject.id)
            let resumeEpisode = latest.flatMap { position in
                episodes.first(where: { $0.id == position.episodeID }) ?? episode(id: position.episodeID)
            }
            let next = nextEpisode(for: subject)
            let activityAt = [
                latest?.updatedAt,
                accountCollectionUpdatedAt[subject.id],
                followChangedAt[subject.id],
            ].compactMap { $0 }.max() ?? .distantPast
            let watched: Int? = episodes.isEmpty
                ? accountCollectionEpStatus[subject.id]
                : episodes.filter { isWatched($0) }.count
            let total: Int? = subject.totalEpisodes > 0
                ? subject.totalEpisodes
                : (episodes.isEmpty ? nil : episodes.count)
            return LibraryEntry(
                subject: subject,
                follow: subject.followState,
                latest: latest,
                activityAt: activityAt,
                resumeEpisode: resumeEpisode,
                nextEpisode: next,
                totalEpisodes: total,
                watchedCount: watched,
                isToday: today.contains(subject.id)
            )
        }
        return Self.sortedLibraryEntries(entries, sort: activeSort)
    }

    /// Jump from「我的」stats / 「查看全部」into the matching library category.
    func openLibrary(filter: LibraryFilter, focusSort: Bool = false) {
        libraryFilter = filter
        selectedTab = .library
        libraryFocusID = focusSort
            ? LibraryFocus.sortID
            : LibraryFocus.filterID(filter)
        navigationExpanded = false
    }

    /// The poster this category should restore when the user enters its wall.
    /// Unknown/removed works fall back to the first visible card.
    func libraryRememberedFocus(in entries: [LibraryEntry]) -> String? {
        guard let id = libraryCategoryFocus[libraryFilter],
              entries.contains(where: { $0.cardFocusID == id }) else { return nil }
        return id
    }

    /// Start an episode from this card. Completed works only start from the top
    /// after an explicit menu choice; the caller decides which command ran.
    func playLibraryEntry(_ entry: LibraryEntry, fromStart: Bool = false) {
        let episodes = episodes(for: entry.subject)
        let episode: Episode?
        var startAt: Double?
        if fromStart {
            episode = entry.nextEpisode ?? episodes.first
        } else if let resume = entry.resumeEpisodeDisplay, let latest = entry.latest, latest.episodeID == resume.id {
            episode = resume
            let resumed = PlaybackProgressPolicy.resumePosition(
                position: latest.positionSeconds,
                duration: latest.durationSeconds
            )
            startAt = resumed > 0 ? resumed : nil
        } else {
            episode = entry.nextEpisode ?? episodes.first
        }
        guard let episode else {
            openLibrarySubject(entry.subject)
            return
        }
        presentPlayer(for: entry.subject, episode: episode, startAt: startAt)
    }

    func openLibrarySubject(_ subject: Subject) {
        let focus = LibraryFocus.posterID(subject.id)
        transitionSourceID = nil
        if selectedTab == .profile {
            profileFocusID = focus
            profilePath.append(.subject(subject.id))
        } else {
            libraryFocusID = focus
            libraryPath.append(.subject(subject.id))
        }
    }

    private static func sortedLibraryEntries(
        _ entries: [LibraryEntry],
        sort: LibrarySort
    ) -> [LibraryEntry] {
        switch sort {
        case .title:
            return entries.sorted { lhs, rhs in
                let order = lhs.subject.title.localizedStandardCompare(rhs.subject.title)
                if order != .orderedSame { return order == .orderedAscending }
                return lhs.subject.id < rhs.subject.id
            }
        case .activity:
            return entries.sorted { lhs, rhs in
                if lhs.activityAt != rhs.activityAt { return lhs.activityAt > rhs.activityAt }
                if lhs.isToday != rhs.isToday { return lhs.isToday }
                let order = lhs.subject.title.localizedStandardCompare(rhs.subject.title)
                if order != .orderedSame { return order == .orderedAscending }
                return lhs.subject.id < rhs.subject.id
            }
        }
    }

    /// Best-effort, bounded episode lists for the first visible page. The card
    /// status line and the explicit "play this card" command need them; without
    /// this the library would only know a subject after opening its detail.
    func preloadLibraryEpisodes(limit: Int = 12) async {
        guard !usesFixtures else { return }
        let now = Date.now
        let targets = Array(libraryEntries().prefix(limit))
        for entry in targets {
            let id = entry.subject.id
            if catalogEpisodes[id] == nil {
                let recentlyTried = libraryEpisodeAttempts[id].map { now.timeIntervalSince($0) < 600 } ?? false
                if !recentlyTried {
                    libraryEpisodeAttempts[id] = now
                    await loadLibraryEpisodes(entry.subject)
                }
            }
            // Card "已看 x/y" needs Bangumi episode states; reuse 600s TTL / single-flight.
            await loadAccountEpisodeStates(entry.subject)
            if Task.isCancelled { return }
        }
    }

    private func loadLibraryEpisodes(_ subject: Subject) async {
        guard subject.isRealCatalog, subject.bgmSubjectId > 0, catalogEpisodes[subject.id] == nil else { return }
        guard !isRefreshingEpisodes.contains(subject.id) else { return }
        isRefreshingEpisodes.insert(subject.id)
        defer { isRefreshingEpisodes.remove(subject.id) }
        let client = catalogClient, address = hubURLString, identity = catalogReadIdentity
        do {
            let list = try await client.episodes(subject.bgmSubjectId)
            try Task.checkCancellation()
            guard address == hubURLString, identity == catalogReadIdentity else { return }
            catalogEpisodes[subject.id] = list.map { $0.episode(subjectID: subject.id) }
        } catch {
            // Keep the shorter card line; the detail page still retries.
        }
    }
}
