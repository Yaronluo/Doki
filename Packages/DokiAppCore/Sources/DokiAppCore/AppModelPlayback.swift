import Foundation
import DokiCore

public enum SubjectWatchAction: Equatable {
    case resume(Episode, seconds: Double)
    case play(Episode)
    case upcoming(Date?)
    case completed
    case unavailable

    public var episode: Episode? {
        switch self {
        case let .resume(episode, _), let .play(episode): episode
        default: nil
        }
    }

    private static let beijingCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar
    }()

    public var title: String {
        switch self {
        case let .resume(episode, seconds):
            return "继续第 \(episode.sort.formatted()) 话 · \(PlaybackProgressPolicy.displayTime(seconds))"
        case let .play(episode):
            return "播放第 \(episode.sort.formatted()) 话"
        case let .upcoming(date):
            if let date {
                let comps = Self.beijingCalendar.dateComponents([.month, .day], from: date)
                if let month = comps.month, let day = comps.day {
                    return "预计 \(month)月\(day)日 放送"
                }
                return "预计 \(date.formatted(.dateTime.month().day())) 放送"
            }
            return "下一话尚未更新"
        case .completed:
            return "已看完 · 选择重看"
        case .unavailable:
            return "暂无可播分集"
        }
    }
}

@MainActor
public extension AppModel {
    var continueWatching: [ContinueWatchingItem] {
        #if DEBUG
        let sourceLibrary = usesFixtures && library.subjects.isEmpty && ProcessInfo.processInfo.arguments.contains("--demo-guest-profile")
            ? DemoLibrary() : library
        #else
        let sourceLibrary = library
        #endif
        let now = Date.now
        var seen = Set<String>()
        var results: [ContinueWatchingItem] = []

        for position in progress.recent {
            guard !seen.contains(position.subjectID) else { continue }
            // Skip accidental taps, source probes, and brief auto-next openings
            // (< 30s or < 5% for short clips) WITHOUT consuming `seen` so an
            // earlier meaningful episode for the same subject still surfaces.
            let isExplicitManualWatch = manualWatchOverrides[position.episodeID] == true
            guard position.isMeaningfulResume || position.isNearEnd || isExplicitManualWatch else {
                continue
            }
            seen.insert(position.subjectID)

            guard hiddenContinueWatching[position.subjectID].map({ $0 < position.updatedAt }) ?? true,
                  let subject = catalogSubjects[position.subjectID] ?? sourceLibrary.subject(id: position.subjectID)
                      ?? Self.fallbackContinueSubject(for: position) else {
                continue
            }

            let followState: Subject.FollowState = subject.isRealCatalog
                ? resolvedFollowState(for: subject.id)
                : (followOverrides[subject.id] ?? subject.followState)
            let statusChangedAt = effectiveCollectionStatusChangedAt(for: subject.id)
            var isRewatch = false
            if followState == .completed || followState == .dropped || followState == .paused {
                // Completed / dropped / paused shows exit Continue Watching unless
                // the user started a new meaningful playback AFTER the status change.
                guard let statusChangedAt, position.updatedAt > statusChangedAt else {
                    continue
                }
                isRewatch = (followState == .completed)
            }

            let chapters = continuityChapters(for: subject, sourceLibrary: sourceLibrary)
            guard let episode = chapters.first(where: { $0.id == position.episodeID })
                ?? Self.fallbackContinueEpisode(for: position) else {
                continue
            }

            let episodeCompleted = isPositionCompletedForContinuity(
                episode: episode,
                position: position,
                subject: subject,
                sourceLibrary: sourceLibrary,
                isRewatch: isRewatch,
                statusChangedAt: statusChangedAt
            )

            if episodeCompleted {
                guard let next = nextContinuityEpisode(
                    after: episode,
                    in: chapters,
                    for: subject,
                    at: now,
                    isRewatch: isRewatch,
                    currentPositionUpdatedAt: position.updatedAt
                ) else {
                    continue
                }
                // Preserve an existing meaningful mid-episode checkpoint on `next`
                // (e.g. watched Ep 10 to 12:00, then rewatched Ep 1 to completion).
                if let existingNextPos = progress(for: next.id),
                   existingNextPos.isMeaningfulResume,
                   !existingNextPos.isCompletedForContinuity,
                   !isRewatch || statusChangedAt.map({ existingNextPos.updatedAt > $0 }) ?? false {
                    let recordedDuration = existingNextPos.durationSeconds
                    let duration = recordedDuration.isFinite && recordedDuration > 0
                        ? recordedDuration
                        : next.durationSeconds
                    results.append(ContinueWatchingItem(
                        subject: subject,
                        episode: next,
                        positionSeconds: existingNextPos.positionSeconds,
                        durationSeconds: duration,
                        updatedAt: max(position.updatedAt, existingNextPos.updatedAt),
                        isNextEpisode: false,
                        isRewatch: isRewatch,
                        isNewEpisode: false
                    ))
                    continue
                }
                let effectiveDate: Date
                let isNewEpisode: Bool
                if !isRewatch, subject.isRealCatalog, let airDate = next.airDate,
                   airDate > position.updatedAt {
                    let clampedAir = min(now, airDate)
                    effectiveDate = max(position.updatedAt, clampedAir)
                    isNewEpisode = now.timeIntervalSince(clampedAir) <= 7 * 86_400
                } else {
                    effectiveDate = position.updatedAt
                    isNewEpisode = false
                }
                results.append(ContinueWatchingItem(
                    subject: subject,
                    episode: next,
                    positionSeconds: 0,
                    durationSeconds: next.durationSeconds,
                    updatedAt: effectiveDate,
                    isNextEpisode: true,
                    isRewatch: isRewatch,
                    isNewEpisode: isNewEpisode
                ))
                continue
            }

            let recordedDuration = position.durationSeconds
            let duration = recordedDuration.isFinite && recordedDuration > 0
                ? recordedDuration
                : episode.durationSeconds
            // When the user explicitly marked a finished episode as unwatched,
            // do not render a misleading 100% bar with "剩不到 1 分钟".
            let displayPosition = (manualWatchOverrides[episode.id] == false && position.isNearEnd)
                ? 0
                : position.positionSeconds
            results.append(ContinueWatchingItem(
                subject: subject,
                episode: episode,
                positionSeconds: displayPosition,
                durationSeconds: duration,
                updatedAt: position.updatedAt,
                isNextEpisode: false,
                isRewatch: isRewatch,
                isNewEpisode: false
            ))
        }

        results.sort { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.subject.id < rhs.subject.id
        }
        return Array(results.prefix(12))
    }

    func hideFromContinueWatching(_ item: ContinueWatchingItem) {
        let hiddenAt = max(Date.now, item.updatedAt)
        hiddenContinueWatching[item.subject.id] = hiddenAt
        if !usesFixtures {
            defaults.set(hiddenContinueWatching, forKey: Self.hiddenContinueWatchingKey)
            markHiddenContinueDirty(subjectID: item.subject.id)
        }
        showToast("已移出继续观看，下次播放时自动恢复")
    }

    func refreshContinueWatchingChapters() async {
        guard !usesFixtures else { return }
        let now = Date.now
        var seen = Set<String>()
        let candidates = progress.recent.compactMap { position -> Subject? in
            guard position.isMeaningfulResume || position.isNearEnd || manualWatchOverrides[position.episodeID] == true else {
                return nil
            }
            guard seen.insert(position.subjectID).inserted,
                  now.timeIntervalSince(position.updatedAt) < 30 * 86400,
                  hiddenContinueWatching[position.subjectID].map({ $0 < position.updatedAt }) ?? true,
                  manualWatchOverrides[position.episodeID] != false,
                  position.isCompletedForContinuity || manualWatchOverrides[position.episodeID] == true || remoteEpisodeStates[position.episodeID] == true,
                  let subject = catalogSubjects[position.subjectID] ?? Self.fallbackContinueSubject(for: position),
                  subject.isRealCatalog else { return nil }
            let chapters = continuityChapters(for: subject, sourceLibrary: library)
            if let current = chapters.first(where: { $0.id == position.episodeID }),
               chapters.contains(where: { $0.sort > current.sort && !isWatched($0) && hasAired($0, for: subject, at: now) }) {
                return nil
            }
            return subject
        }
        for subject in candidates.prefix(8) {
            guard !Task.isCancelled, playerRoute == nil, selectedTab == .discover || selectedTab == .profile else { return }
            let previous = catalogEpisodes[subject.id]
            _ = try? await resolveCatalogEpisodes(subjectID: subject.id, bangumiID: subject.bgmSubjectId, revalidate: true)
            if previous != catalogEpisodes[subject.id] { schedulePersistCatalog() }
        }
    }

    private func effectiveCollectionStatusChangedAt(for subjectID: String) -> Date? {
        if let tracked = collectionStateChangedAt[subjectID] {
            if let synced = syncedCollectionRecords[subjectID]?.updatedAt {
                return max(tracked, synced)
            }
            return tracked
        }
        return [
            accountCollectionUpdatedAt[subjectID],
            syncedCollectionRecords[subjectID]?.updatedAt
        ].compactMap { $0 }.max()
    }

    private func effectiveManualWatchChangedAt(for episodeID: String) -> Date? {
        [
            manualWatchChangedAt[episodeID],
            syncedWatchedRecords[episodeID]?.updatedAt
        ].compactMap { $0 }.max()
    }

    private func continuityChapters(for subject: Subject, sourceLibrary: DemoLibrary) -> [Episode] {
        guard subject.isRealCatalog else { return sourceLibrary.episodes(for: subject) }
        if let cached = catalogEpisodes[subject.id], !cached.isEmpty {
            return cached
        }
        if let record = catalogDB.episodeRecord(for: subject.id), !record.episodes.isEmpty {
            return record.episodes.sorted { $0.sort < $1.sort }
        }
        return []
    }

    private func isPositionCompletedForContinuity(
        episode: Episode,
        position: PlaybackPosition,
        subject: Subject,
        sourceLibrary: DemoLibrary,
        isRewatch: Bool,
        statusChangedAt: Date?
    ) -> Bool {
        let manualTimestamp = effectiveManualWatchChangedAt(for: episode.id)
        if let manual = manualWatchOverrides[episode.id] {
            if !manual {
                // Respect explicit "unwatched" unless the user completed it again afterwards.
                if let manualTimestamp, position.updatedAt > manualTimestamp, position.isCompletedForContinuity {
                    return true
                }
                return false
            }
            // A stale manual watched flag from before a new mid-episode
            // playback must not kick an active rewatch out of Continue Watching.
            if let manualTimestamp, manualTimestamp < position.updatedAt,
               position.isMeaningfulResume, !position.isCompletedForContinuity {
                return false
            }
            return true
        }
        if position.isCompletedForContinuity {
            return true
        }
        if isRewatch {
            return false
        }
        if remoteEpisodeStates[episode.id] == true {
            // If the user explicitly started replaying an older watched episode
            // AFTER the last Bangumi collection update and paused mid-way, keep
            // resuming it rather than silently discarding their rewatch position.
            if let statusChangedAt, position.updatedAt > statusChangedAt, position.isMeaningfulResume {
                return false
            }
            return true
        }
        if !subject.isRealCatalog {
            return sourceLibrary.isWatched(subject: subject, episode: episode, progress: progress)
        }
        return false
    }

    private func nextContinuityEpisode(
        after episode: Episode,
        in chapters: [Episode],
        for subject: Subject,
        at now: Date,
        isRewatch: Bool,
        currentPositionUpdatedAt: Date
    ) -> Episode? {
        if isRewatch {
            // Compare against `currentPositionUpdatedAt` (not the original
            // completion date) so 2nd, 3rd, and Nth rewatches all advance
            // cleanly through every aired episode while still honoring a newer
            // manual "标记本集已看" skip on the promoted episode.
            return chapters.first { candidate in
                guard candidate.sort > episode.sort, hasAired(candidate, for: subject, at: now) else {
                    return false
                }
                if let pos = progress(for: candidate.id),
                   pos.updatedAt > currentPositionUpdatedAt,
                   pos.isCompletedForContinuity {
                    return false
                }
                if manualWatchOverrides[candidate.id] == true,
                   let ts = effectiveManualWatchChangedAt(for: candidate.id),
                   ts > currentPositionUpdatedAt {
                    return false
                }
                return true
            }
        }
        return chapters.first { candidate in
            candidate.sort > episode.sort
                && !watchedForContinuity(candidate)
                && hasAired(candidate, for: subject, at: now)
        }
    }

    private func hasAired(_ episode: Episode, for subject: Subject, at now: Date) -> Bool {
        if !subject.isRealCatalog { return episode.availability == .available }
        let resolved = effectiveEpisodeAirDateResolution(episode, for: subject)
        guard let airDate = resolved.date else { return episode.availability == .available }
        if resolved.hasExactClock {
            return airDate <= now
        }
        let calendar = DiscoveryPolicy.calendar
        let airDay = calendar.startOfDay(for: airDate)
        let today = calendar.startOfDay(for: now)
        if airDay < today { return true }
        guard airDay == today else { return false }
        if let airing = calendarAiringDisplay(for: subject, on: now, calendar: calendar) {
            return airing.shortLabel.hasPrefix("已播 ")
        }
        return episode.availability == .available
    }

    private func watchedForContinuity(_ episode: Episode) -> Bool {
        if let manual = manualWatchOverrides[episode.id] { return manual }
        return isWatched(episode) || progress(for: episode.id)?.isCompletedForContinuity == true
    }

    func subjectWatchAction(for subject: Subject) -> SubjectWatchAction {
        let now = Date.now
        let chapters = continuityChapters(for: subject, sourceLibrary: library)
        let eligible = chapters.filter { episode in
            hasAired(episode, for: subject, at: now) || (subject.isRealCatalog && episode.airDate == nil)
        }
        let followState: Subject.FollowState = subject.isRealCatalog
            ? resolvedFollowState(for: subject.id)
            : (followOverrides[subject.id] ?? subject.followState)
        let statusChangedAt = effectiveCollectionStatusChangedAt(for: subject.id)

        // Active rewatch of a completed show: match Continue Watching so the
        // detail primary button resumes or advances the rewatch cleanly.
        if followState == .completed,
           let statusChangedAt,
           let latest = latestMeaningfulPosition(for: subject.id),
           latest.updatedAt > statusChangedAt,
           let current = eligible.first(where: { $0.id == latest.episodeID }) {
            let completed = isPositionCompletedForContinuity(
                episode: current,
                position: latest,
                subject: subject,
                sourceLibrary: library,
                isRewatch: true,
                statusChangedAt: statusChangedAt
            )
            if !completed {
                let position = savedResumeSeconds(for: current)
                return position > 3 ? .resume(current, seconds: position) : .play(current)
            }
            if let next = nextContinuityEpisode(
                after: current,
                in: eligible,
                for: subject,
                at: now,
                isRewatch: true,
                currentPositionUpdatedAt: latest.updatedAt
            ) {
                let position = savedResumeSeconds(for: next)
                if let nextPos = progress(for: next.id),
                   nextPos.isMeaningfulResume,
                   !nextPos.isCompletedForContinuity,
                   nextPos.updatedAt > statusChangedAt,
                   position > 3 {
                    return .resume(next, seconds: position)
                }
                return .play(next)
            }
            return .completed
        }

        let target: Episode?
        if let manual = eligible.first(where: { manualWatchOverrides[$0.id] == false }) {
            target = manual
        } else if followState == .completed, !eligible.isEmpty {
            // An already-completed show without an active post-completion
            // rewatch (handled above) stays `.completed` even if individual
            // episodes were never marked watched on Bangumi.
            return .completed
        } else if let latest = latestMeaningfulPosition(for: subject.id),
                  let current = eligible.first(where: { $0.id == latest.episodeID }) {
            let completed = isPositionCompletedForContinuity(
                episode: current,
                position: latest,
                subject: subject,
                sourceLibrary: library,
                isRewatch: false,
                statusChangedAt: statusChangedAt
            )
            target = !completed ? current : eligible.first {
                $0.sort > current.sort && !watchedForContinuity($0) && hasAired($0, for: subject, at: now)
            }
        } else {
            target = eligible.first { !watchedForContinuity($0) }
        }
        if let target {
            let position = savedResumeSeconds(for: target)
            return position > 3 ? .resume(target, seconds: position) : .play(target)
        }
        if let future = chapters.first(where: { episode in
            !watchedForContinuity(episode) && !hasAired(episode, for: subject, at: now)
                && (episode.airDate != nil || episode.availability == .scheduled)
        }) { return .upcoming(effectiveEpisodeAirDate(future, for: subject)) }
        let latest = latestMeaningfulPosition(for: subject.id) ?? latestPosition(for: subject.id)
        if !eligible.isEmpty && eligible.allSatisfy({ watchedForContinuity($0) })
            && (subject.totalEpisodes <= 0 || eligible.count >= subject.totalEpisodes) {
            return .completed
        }
        if latest?.isCompletedForContinuity == true && !chapters.isEmpty { return .upcoming(nil) }
        return .unavailable
    }

    /// Most recent playback record for a subject that crossed the meaningful
    /// resume threshold (or reached end / explicit manual watch), ignoring
    /// accidental brief taps or auto-next openings.
    private func latestMeaningfulPosition(for subjectID: String) -> PlaybackPosition? {
        progress.recent.first { position in
            position.subjectID == subjectID
                && (position.isMeaningfulResume || position.isNearEnd || manualWatchOverrides[position.episodeID] == true)
        }
    }

    private static func fallbackContinueSubject(for position: PlaybackPosition) -> Subject? {
        guard let title = position.subjectTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return nil
        }
        let bgmID = position.bgmSubjectID ?? (position.subjectID.hasPrefix("bgm-") ? Int(position.subjectID.dropFirst(4)) ?? 0 : 0)
        guard bgmID > 0 else { return nil }
        return Subject(
            id: position.subjectID,
            bgmSubjectId: bgmID,
            title: title,
            originalTitle: title,
            tagline: "",
            synopsis: "",
            year: 0,
            season: "",
            genres: [],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#3C5E8C",
            rating: nil,
            totalEpisodes: 0,
            weekday: 1,
            broadcastTime: "",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            posterURL: position.posterURL,
            cardPosterURL: position.posterURL
        )
    }

    private static func fallbackContinueEpisode(for position: PlaybackPosition) -> Episode? {
        guard position.bgmEpisodeID != nil || position.episodeNumber != nil else { return nil }
        let bgmEpisodeID = position.bgmEpisodeID ?? (position.episodeID.hasPrefix("bgm-ep-") ? Int(position.episodeID.dropFirst(7)) ?? 0 : 0)
        let number = position.episodeNumber ?? 1
        let sort = position.episodeSort ?? Double(number)
        let title = position.episodeTitle ?? ""
        return Episode(
            id: position.episodeID,
            bgmEpisodeId: bgmEpisodeID,
            subjectID: position.subjectID,
            number: number,
            sort: sort,
            title: title,
            synopsis: "",
            durationSeconds: position.durationSeconds,
            airDate: nil,
            availability: .available
        )
    }

    func subject(id: String) -> Subject? {
        var value = catalogSubjects[id] ?? library.subject(id: id)
        #if DEBUG
        // A self-made missing-artwork fixture can exercise an actual rejected
        // image connection without contacting a provider or changing routing.
        if usesFixtures, id == "demo-subject-07",
           ProcessInfo.processInfo.arguments.contains("--demo-failed-detail-artwork") {
            value?.backdropURL = URL(string: "http://127.0.0.1:9/doki-missing-artwork.png")
        }
        #endif
        return value
    }

    func episodes(for subject: Subject) -> [Episode] {
        subject.isRealCatalog ? (catalogEpisodes[subject.id] ?? []) : library.episodes(for: subject)
    }

    func episode(id: String) -> Episode? {
        guard id.hasPrefix("bgm-ep-") || id.hasPrefix("local-") else { return library.episode(id: id) }
        if let indexed = catalogEpisodeIndex[id] { return indexed }
        let found = catalogEpisodes.values.lazy.flatMap { $0 }.first { $0.id == id }
        if let found { catalogEpisodeIndex[id] = found }
        return found
    }

    /// Keep history rows O(1) per episode even when many subjects have been
    /// opened. The index is rebuilt on the (relatively rare) episode-list
    /// replacement, not on every lookup.
    func rebuildEpisodeIndex() {
        var index: [String: Episode] = [:]
        index.reserveCapacity(catalogEpisodes.values.reduce(0) { $0 + $1.count })
        for episodes in catalogEpisodes.values {
            for episode in episodes { index[episode.id] = episode }
        }
        catalogEpisodeIndex = index
    }

    func progress(for episodeID: String) -> PlaybackPosition? {
        progress.position(for: episodeID)
    }

    /// Where an in-player episode change should start. A saved position is
    /// kept; only the last few seconds of this episode begin again at zero.
    func savedResumeSeconds(for episode: Episode) -> Double {
        guard let saved = progress(for: episode.id) else { return 0 }
        return PlaybackProgressPolicy.resumePosition(position: saved.positionSeconds, duration: saved.durationSeconds)
    }

    func fraction(for episode: Episode) -> Double? {
        guard let position = progress(for: episode.id), position.positionSeconds > 0 else {
            return nil
        }
        return position.fraction
    }

    func latestPosition(for subjectID: String) -> PlaybackPosition? {
        progress.latestPosition(forSubject: subjectID)
    }

    func nextEpisode(for subject: Subject) -> Episode? {
        let candidates = episodes(for: subject).filter { subject.isRealCatalog || $0.availability == .available }
        // A deliberate "unwatched" selection takes precedence over checkpoints
        // from a later episode, including a completed subject's inferred status.
        if let manual = candidates.first(where: { manualWatchOverrides[$0.id] == false }) { return manual }
        if let latest = latestPosition(for: subject.id),
           let episode = candidates.first(where: { $0.id == latest.episodeID }) {
            if !isWatched(episode) { return episode }
            return candidates.first { $0.sort > episode.sort && !isWatched($0) }
        }
        return candidates.first { !isWatched($0) }
    }

    func isWatched(_ episode: Episode) -> Bool {
        if let manual = manualWatchOverrides[episode.id] { return manual }
        if let remote = remoteEpisodeStates[episode.id] { return remote }
        guard let subject = subject(id: episode.subjectID) else { return false }
        return !subject.isRealCatalog && library.isWatched(subject: subject, episode: episode, progress: progress)
    }

    func presentPlayer(for subject: Subject, episode: Episode, startAt: Double? = nil) {
        DokiPerformance.signposter.emitEvent("Play requested")
        if isEpisodeOfflineDownloaded(episode.id),
           let manifest = listedOfflinePacks().first(where: { $0.episodeID == episode.id }) {
            let store = offlinePackStore()
            if let timeline = store.loadDanmakuTimeline(for: manifest) {
                offlinePackTimelines[manifest.episodeID] = timeline
                danmakuRevision &+= 1
            }
            let resume = startAt ?? PlaybackProgressPolicy.resumePosition(
                position: progress(for: episode.id)?.positionSeconds ?? 0,
                duration: manifest.durationSeconds ?? episode.durationSeconds
            )
            playerRoute = store.playbackRoute(for: manifest, startAtSeconds: resume)
            refreshTopShelfSnapshot()
            return
        }
        guard !subject.isRealCatalog else {
            sourceSelection = DirectSourceSelection(subject: subject, episode: episode, startAt: startAt)

            return
        }
        let resume = startAt ?? PlaybackProgressPolicy.resumePosition(
            position: progress(for: episode.id)?.positionSeconds ?? 0,
            duration: episode.durationSeconds
        )
        playerRoute = PlaybackRoute(
            subject: subject,
            episode: episode,
            sourceID: selectedSourceID,
            startAtSeconds: resume
        )
    }

    func playPrimary(for subject: Subject) {
        guard let episode = nextEpisode(for: subject) else {
            showToast("当前没有可播放的章节")
            return
        }
        presentPlayer(for: subject, episode: episode)
    }

    func resume(_ item: ContinueWatchingItem) {
        DokiPerformance.signposter.emitEvent("Continue watching selected")
        if item.isNextEpisode {
            presentPlayer(for: item.subject, episode: item.episode, startAt: 0)
            return
        }
        let duration = progress(for: item.episode.id)?.durationSeconds ?? item.episode.durationSeconds
        let startAt: Double
        if duration.isFinite, duration > 0 {
            startAt = PlaybackProgressPolicy.resumePosition(position: item.positionSeconds, duration: duration)
        } else if item.positionSeconds.isFinite, item.positionSeconds > 0 {
            startAt = item.positionSeconds
        } else {
            startAt = 0
        }
        presentPlayer(for: item.subject, episode: item.episode, startAt: startAt)
    }

    func playbackSubject(for route: PlaybackRoute) -> Subject? {
        if let existing = subject(id: route.subjectID) {
            return existing
        }
        guard Subject.isCatalogSubjectID(route.subjectID) else {
            return nil
        }
        let bgmID = route.subjectID.hasPrefix("bgm-") ? (Int(route.subjectID.dropFirst(4)) ?? 0) : 0
        if route.subjectID.hasPrefix("bgm-"), bgmID <= 0 {
            return nil
        }
        let saved = progress(for: route.episodeID)
        let title = route.subjectTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = title.isEmpty ? (saved?.subjectTitle ?? "未知条目") : title
        return Subject(
            id: route.subjectID,
            bgmSubjectId: bgmID,
            title: effectiveTitle,
            originalTitle: effectiveTitle,
            tagline: "",
            synopsis: "",
            year: 0,
            season: "",
            genres: [],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#3C5E8C",
            rating: nil,
            totalEpisodes: 0,
            weekday: 1,
            broadcastTime: "",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            posterURL: saved?.posterURL,
            cardPosterURL: saved?.posterURL
        )
    }

    func playbackEpisode(for route: PlaybackRoute) -> Episode? {
        if let existing = episode(id: route.episodeID) {
            return existing
        }
        guard Subject.isCatalogSubjectID(route.subjectID) || route.episodeID.hasPrefix("bgm-ep-") else {
            return nil
        }
        let saved = progress(for: route.episodeID)
        let bgmEpisodeID = saved?.bgmEpisodeID
            ?? (route.episodeID.hasPrefix("bgm-ep-") ? Int(route.episodeID.dropFirst(7)) ?? 0 : 0)
        let duration = route.durationSeconds > 0 ? route.durationSeconds : (saved?.durationSeconds ?? 0)
        return Episode(
            id: route.episodeID,
            bgmEpisodeId: bgmEpisodeID,
            subjectID: route.subjectID,
            number: route.episodeNumber,
            sort: saved?.episodeSort ?? Double(route.episodeNumber),
            title: route.episodeTitle,
            synopsis: "",
            durationSeconds: duration,
            airDate: nil,
            availability: .available
        )
    }

    func recordPlayback(
        route: PlaybackRoute,
        position: Double,
        duration: Double,
        reason: PlaybackCheckpointReason = .periodic
    ) {
        guard playerRoute != nil, activePlaybackRouteID == route.id else { return }
        if position > 1, let origin = directPlaybackOrigins[route.id], preferredOnlineRules.first != origin.rule.id {
            preferredOnlineRules.removeAll { $0 == origin.rule.id }; preferredOnlineRules.insert(origin.rule.id, at: 0)
            preferredOnlineRules = Array(preferredOnlineRules.prefix(20))
            defaults.set(preferredOnlineRules, forKey: "doki.source.preferred.v1")
        }
        let subject = subject(id: route.subjectID)
        let resolvedEpisode = episode(id: route.episodeID)
        let bgmSubjectID = subject?.bgmSubjectId ?? (route.subjectID.hasPrefix("bgm-") ? Int(route.subjectID.dropFirst(4)) : nil)
        let bgmEpisodeID = resolvedEpisode?.bgmEpisodeId ?? (route.episodeID.hasPrefix("bgm-ep-") ? Int(route.episodeID.dropFirst(7)) : nil)
        let sameScope = homeSyncStorageScope == activePlaybackHomeScope && accountScope == activePlaybackBangumiScope
        var journal = sameScope || homeSyncStorageScope == nil ? progress : deviceProgress ?? ProgressBook()
        let firstCheckpoint = journal.position(for: route.episodeID) == nil
        journal.record(
            subjectID: route.subjectID,
            episodeID: route.episodeID,
            positionSeconds: position,
            durationSeconds: duration,
            sourceID: route.sourceID,
            subjectTitle: subject?.title ?? route.subjectTitle,
            episodeTitle: resolvedEpisode?.title ?? route.episodeTitle,
            episodeNumber: resolvedEpisode?.number ?? route.episodeNumber,
            episodeSort: resolvedEpisode?.sort,
            posterURL: subject?.posterURL,
            bgmSubjectID: bgmSubjectID,
            bgmEpisodeID: bgmEpisodeID
        )
        if !sameScope, homeSyncStorageScope != nil {
            deviceProgress = journal
            persistPlaybackEntryAsync(journal.position(for: route.episodeID), scope: "device", mirrorToDevice: false)
            return
        }
        progress = journal
        let recordedEntry = progress.position(for: route.episodeID)
        let dbScope = homeSyncStorageScope ?? "device"
        if !usesFixtures, !route.subjectID.hasPrefix("demo-") {
            if homeSyncStorageScope != nil, let entry = recordedEntry {
                deviceProgress?.merge(ProgressBook([entry]))
            }
            progressSyncState.markRecorded(episodeID: route.episodeID, sessionID: route.id, explicitSeek: reason == .seek)
        }
        if reason != .periodic && reason != .seek {
            persistPlaybackEntryAsync(recordedEntry, scope: dbScope, mirrorToDevice: homeSyncStorageScope != nil)
            scheduleProgressSync(reason: .playbackEvent)
        } else if reason == .seek {
            persistPlaybackEntryAsync(recordedEntry, scope: dbScope, mirrorToDevice: homeSyncStorageScope != nil)
            scheduleProgressSync(reason: .playbackEvent)
        } else if reason == .periodic {
            if let recordedEntry, !usesFixtures {
                userDB.upsertProgress(recordedEntry, scope: dbScope)
            }
            scheduleProgressSync(reason: .periodic)
        }
        if firstCheckpoint, !usesFixtures { schedulePersistCatalog() }
        // The journal stores positions from seeks and pauses as well. Only
        // the player may attest that playback crossed the watched threshold.
        // Skip Bangumi episode auto-marking when rewatching a show already
        // marked overall `.completed`: pushing a per-episode write would bump
        // Bangumi's collection `updated_at` past this rewatch checkpoint and
        // unexpectedly dismiss "重温 · 下一集" on the next account refresh.
        guard sameScope, Subject.isCatalogSubjectID(route.subjectID),
              resolvedFollowState(for: route.subjectID) != .completed,
              reason == .watched || reason == .ended,
              PlaybackProgressPolicy.isWatched(
                  position: position,
                  duration: duration,
                  thresholdPercent: bangumiSyncPolicy.watchThresholdPercent
              ),
              manualWatchOverrides[route.episodeID] != false,
              remoteEpisodeStates[route.episodeID] != true,
              !automaticallyMarkedSessions.contains(route.id) else { return }
        automaticallyMarkedSessions.insert(route.id)
        manualWatchOverrides[route.episodeID] = true
        if let resolvedEpisode {
            recordSyncedWatchedEpisode(resolvedEpisode, watched: true)
        }
        if let bgmEpisodeID, bgmEpisodeID > 0, let bgmSubjectID, bgmSubjectID > 0,
           !queueHasPendingEpisode(bgmEpisodeID) {
            enqueueWatch(episodeID: route.episodeID, bgmEpisodeID: bgmEpisodeID,
                         subjectBGMID: bgmSubjectID, watched: true)
        }
        persistPlaybackEntryAsync(recordedEntry, scope: dbScope, mirrorToDevice: homeSyncStorageScope != nil)
    }

    func markWatched(_ episode: Episode, watched: Bool) {
        manualWatchOverrides[episode.id] = watched
        flushPendingWrites()
        if Subject.isCatalogSubjectID(episode.subjectID) {
            recordSyncedWatchedEpisode(episode, watched: watched)
            if episode.subjectID.hasPrefix("bgm-"), canQueueBangumiWatch, !episode.isProvisional, episode.bgmEpisodeId > 0 {
                enqueueWatch(episode, watched: watched)
                showToast((watched ? "已标记为已看" : "已标记为未看") + "（待同步 Bangumi）")
            } else if progressSyncConfig.isEnabled && progressSyncConfig.isConfigured && progressSyncUserKey != nil {
                showToast((watched ? "已标记为已看" : "已标记为未看") + "（云端同步）")
            } else {
                showToast((watched ? "已标记为已看" : "已标记为未看") + "（本机）")
            }
            return
        }
        if watched {
            progress.record(
                subjectID: episode.subjectID,
                episodeID: episode.id,
                positionSeconds: episode.durationSeconds,
                durationSeconds: episode.durationSeconds,
                sourceID: selectedSourceID,
                subjectTitle: subject(id: episode.subjectID)?.title,
                episodeTitle: episode.title,
                episodeNumber: episode.number,
                episodeSort: episode.sort,
                posterURL: subject(id: episode.subjectID)?.posterURL,
                bgmSubjectID: subject(id: episode.subjectID)?.bgmSubjectId,
                bgmEpisodeID: episode.bgmEpisodeId
            )
            showToast("已标记第 \(episode.number) 话为已看")
        } else {
            progress.clear(episodeID: episode.id)
            showToast("已取消已看标记")
        }
    }

    func resetDemoProgress() {
        let real = progress.positions.values.filter { !$0.subjectID.hasPrefix("demo-") }
        progress = ProgressBook(Array(real) + Array(library.seededProgress().positions.values))
        manualWatchOverrides = manualWatchOverrides.filter { !$0.key.hasPrefix("demo-") }
        showToast("本地演示进度已恢复")
    }
}
