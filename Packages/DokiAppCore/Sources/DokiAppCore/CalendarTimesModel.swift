import Foundation
import DokiCore

/// A resolved presentation value for one subject on one broadcast day.
/// `shortLabel` is used on the poster; `label` is used in the stage.
public struct CalendarAiringDisplay: Equatable, Sendable {
    public let shortLabel: String
    public let label: String
    public let sortMinutes: Int
}

/// Pre-resolved broadcast entry for one day so all three platforms compute
/// completion filtering, airing displays, follow states, and ordering once.
public struct CalendarDayEntry: Identifiable, Equatable, Sendable {
    public let subject: Subject
    public let airingDisplay: CalendarAiringDisplay?
    public let isFollowed: Bool

    public var id: String { subject.id }

    public init(
        subject: Subject,
        airingDisplay: CalendarAiringDisplay?,
        isFollowed: Bool
    ) {
        self.subject = subject
        self.airingDisplay = airingDisplay
        self.isFollowed = isFollowed
    }
}

private struct CachedBgmlist: Codable, Sendable {
    let fetchedAt: Date
    let schedule: BgmlistSchedule
}

@MainActor
public extension AppModel {
    private static let bgmlistCacheKey = "bgmlist-onair-v1"
    private static let bgmlistTTL: TimeInterval = 6 * 60 * 60
    private static let bgmlistMaxStale: TimeInterval = 48 * 60 * 60
    private static let calendarCompletionVerifyTTL: TimeInterval = 6 * 60 * 60

    /// Seven-day rolling window around today. Fixtures use the demo library's
    /// reference date so the fixture episode dates and the rail stay aligned.
    var calendarWindow: [Date] {
        let calendar = Calendar.current
        let base = usesFixtures ? library.referenceDate : Date.now
        let today = calendar.startOfDay(for: base)
        let upper = calendarExtendedDays ? 11 : 4
        return (-2...upper).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    func normalizeCalendarSelection() {
        let window = calendarWindow
        guard !window.isEmpty else { return }
        guard window.contains(where: { Calendar.current.isDate($0, inSameDayAs: selectedCalendarDate) }) else {
            selectedCalendarDate = window[2]
            calendarFocusID = nil
            return
        }
        selectedCalendarDate = Calendar.current.startOfDay(for: selectedCalendarDate)
    }

    func calendarSubjects(for date: Date) -> [Subject] {
        let subjects: [Subject]
        if usesFixtures {
            subjects = library.airingEntries(on: date).map(\.subject)
        } else {
            subjects = calendarSubjects(on: date)
        }
        var seen = Set<String>()
        return subjects.filter { seen.insert($0.id).inserted }
    }

    /// Whether the subject is actively being watched ("在看").
    /// Other Bangumi collection states (planned/completed/paused/dropped) stay in
    /// the library but must not appear in "我的在追" or personal airing rails.
    func calendarIsFollowed(_ subject: Subject) -> Bool {
        if usesFixtures { return subject.followState == .watching }
        return resolvedFollowState(for: subject.id) == .watching
    }

    /// Whether `subject` has positive evidence (complete Bangumi main episode
    /// dates, bgmlist explicit `end`, or TMDB airing snapshot) proving it
    /// finished airing before `date`. Unknown metadata never hides an active show.
    func isCalendarSubjectEnded(
        _ subject: Subject,
        on date: Date,
        calendar: Calendar = .current
    ) -> Bool {
        guard !usesFixtures, subject.isRealCatalog else { return false }
        _ = calendarCompletionRevision
        return CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: catalogEpisodes[subject.id] ?? [],
            tmdbAiring: episodeStillRecords[subject.id]?.airing,
            bgmlistEndDate: calendarBgmlistEndDates[subject.bgmSubjectId],
            on: date,
            calendar: calendar
        )
    }

    /// Returns the active weekly bgmlist airing slot for `subject` on `date`,
    /// or `nil` when bgmlist marks it ended or local completion evidence proves
    /// the series already finished before `date`.
    func activeCalendarAiring(
        for subject: Subject,
        on date: Date = .now,
        calendar: Calendar = .current
    ) -> BgmlistAiring? {
        guard let airing = calendarAirings[subject.bgmSubjectId], !airing.isEnded else {
            return nil
        }
        guard !isCalendarSubjectEnded(subject, on: date, calendar: calendar) else {
            return nil
        }
        return airing
    }

    func calendarAiringDisplay(for subject: Subject, on date: Date, calendar: Calendar = .current) -> CalendarAiringDisplay? {
        let isToday = calendar.isDateInToday(date)
        let nowComponents = calendar.dateComponents([.hour, .minute], from: .now)
        let nowMinutes = (nowComponents.hour ?? 0) * 60 + (nowComponents.minute ?? 0)
        if usesFixtures {
            guard let entry = library.airingEntries(on: date).first(where: { $0.subject.id == subject.id }) else {
                return nil
            }
            let components = calendar.dateComponents([.hour, .minute], from: entry.airDate)
            let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            let time = String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
            let prefix = isToday ? (minutes <= nowMinutes ? "已播 " : "稍后 ") : ""
            return CalendarAiringDisplay(shortLabel: prefix + time, label: "\(prefix)\(time) 播出", sortMinutes: minutes)
        }
        guard let airing = activeCalendarAiring(for: subject, on: date, calendar: calendar) else { return nil }
        let weekday = Self.calendarWeekday(for: date, calendar: calendar)
        let baseShort = airing.shortLabel(for: weekday)
        let mins = airing.sortMinutes(for: weekday)
        let prefix = (isToday && !baseShort.isEmpty) ? (mins <= nowMinutes ? "已播 " : "稍后 ") : ""
        return CalendarAiringDisplay(
            shortLabel: prefix + baseShort,
            label: prefix + airing.label(for: weekday),
            sortMinutes: mins
        )
    }

    /// Single-pass time-first ordering with pre-resolved airing displays and
    /// follow states so views never re-run `isCalendarSubjectEnded` or date math.
    func calendarSortedDayEntries(on date: Date, calendar: Calendar = .current) -> [CalendarDayEntry] {
        let isToday = calendar.isDateInToday(date)
        let nowComponents = calendar.dateComponents([.hour, .minute], from: .now)
        let nowMinutes = (nowComponents.hour ?? 0) * 60 + (nowComponents.minute ?? 0)

        let entries: [CalendarDayEntry]
        if usesFixtures {
            let rawEntries = library.airingEntries(on: date)
            var seen = Set<String>()
            entries = rawEntries.compactMap { entry in
                guard seen.insert(entry.subject.id).inserted else { return nil }
                let comps = calendar.dateComponents([.hour, .minute], from: entry.airDate)
                let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
                let time = String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
                let prefix = isToday ? (minutes <= nowMinutes ? "已播 " : "稍后 ") : ""
                let display = CalendarAiringDisplay(
                    shortLabel: prefix + time,
                    label: "\(prefix)\(time) 播出",
                    sortMinutes: minutes
                )
                return CalendarDayEntry(
                    subject: entry.subject,
                    airingDisplay: display,
                    isFollowed: entry.subject.followState == .watching
                )
            }
        } else {
            let subjects = calendarSubjects(for: date)
            let weekday = Self.calendarWeekday(for: date, calendar: calendar)
            entries = subjects.map { subject in
                let display: CalendarAiringDisplay?
                if let airing = calendarAirings[subject.bgmSubjectId], !airing.isEnded {
                    let baseShort = airing.shortLabel(for: weekday)
                    let mins = airing.sortMinutes(for: weekday)
                    let prefix = (isToday && !baseShort.isEmpty) ? (mins <= nowMinutes ? "已播 " : "稍后 ") : ""
                    display = CalendarAiringDisplay(
                        shortLabel: prefix + baseShort,
                        label: prefix + airing.label(for: weekday),
                        sortMinutes: mins
                    )
                } else {
                    display = nil
                }
                return CalendarDayEntry(
                    subject: subject,
                    airingDisplay: display,
                    isFollowed: resolvedFollowState(for: subject.id) == .watching
                )
            }
        }

        return entries.sorted { lhs, rhs in
            switch (lhs.airingDisplay?.sortMinutes, rhs.airingDisplay?.sortMinutes) {
            case let (left?, right?):
                if left != right { return left < right }
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                break
            }
            if lhs.isFollowed != rhs.isFollowed { return lhs.isFollowed }
            return lhs.subject.title.localizedStandardCompare(rhs.subject.title) == .orderedAscending
        }
    }

    /// Time-first ordering: known slots ascending, then followed subjects,
    /// then title. Unknown slots stay at the end and are never synthesized.
    func calendarSortedSubjects(on date: Date, calendar: Calendar = .current) -> [Subject] {
        calendarSortedDayEntries(on: date, calendar: calendar).map(\.subject)
    }

    /// Unique subjects and followed subjects across the visible seven days.
    func calendarWindowStats() -> (total: Int, followed: Int) {
        var subjects: [String: Subject] = [:]
        for day in calendarWindow {
            for subject in calendarSubjects(for: day) { subjects[subject.id] = subject }
        }
        let followed = subjects.values.filter { calendarIsFollowed($0) }.count
        return (subjects.count, followed)
    }

    func calendarRelativePrefix(for date: Date) -> String {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: usesFixtures ? library.referenceDate : Date.now)
        if calendar.isDate(date, inSameDayAs: today) { return "今天" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
           calendar.isDate(date, inSameDayAs: tomorrow) { return "明天" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
           calendar.isDate(date, inSameDayAs: yesterday) { return "昨天" }
        return DokiDate.weekdayName(calendar.component(.weekday, from: date))
    }

    func calendarDayDescriptor(for date: Date) -> String {
        let calendar = Calendar.current
        return "\(calendarRelativePrefix(for: date)) · \(DokiDate.shortDate(date)) \(DokiDate.weekdayName(calendar.component(.weekday, from: date)))"
    }

    static func calendarWeekday(for date: Date, calendar: Calendar = .current) -> Int {
        ((calendar.component(.weekday, from: date) + 5) % 7) + 1
    }

    /// Synchronously restores cached bgmlist clocks and end dates on cold launch
    /// so sidebars and discovery schedules show broadcast times immediately
    /// before the user opens the Calendar tab.
    func restoreCalendarTimes() {
        guard !usesFixtures else { return }
        guard let cached: CachedBgmlist = contentStore.read(Self.bgmlistCacheKey)
            .flatMap({ try? JSONDecoder().decode(CachedBgmlist.self, from: $0) }) else {
            return
        }
        let age = Date.now.timeIntervalSince(cached.fetchedAt)
        guard age >= 0, age <= Self.bgmlistMaxStale else { return }
        calendarAirings = cached.schedule.airings(asOf: .now)
        calendarBgmlistEndDates = cached.schedule.endDates()
        calendarTimesUpdatedAt = cached.fetchedAt
    }

    /// Coalesced, cache-first load. Catalog rendering never waits for this.
    func loadCalendarTimes(force: Bool = false) async {
        guard !usesFixtures else { return }
        if let task = calendarTimesTask {
            await task.value
            return
        }
        let task = Task { @MainActor [weak self] in
            await self?.performCalendarTimesLoad(force: force)
            self?.calendarTimesTask = nil
        }
        calendarTimesTask = task
        await task.value
    }

    private func performCalendarTimesLoad(force: Bool) async {
        // Fast path: already loaded in memory and still within TTL — skip disk I/O
        // and avoid redundant @Observable broadcasts on tab switches.
        if !force,
           !calendarAirings.isEmpty,
           let updatedAt = calendarTimesUpdatedAt,
           Date.now.timeIntervalSince(updatedAt) < Self.bgmlistTTL {
            if calendarTimesError != nil { calendarTimesError = nil }
            return
        }
        let cached: CachedBgmlist? = contentStore.read(Self.bgmlistCacheKey)
            .flatMap { try? JSONDecoder().decode(CachedBgmlist.self, from: $0) }
        if let cached {
            calendarAirings = cached.schedule.airings(asOf: .now)
            calendarBgmlistEndDates = cached.schedule.endDates()
            calendarTimesUpdatedAt = cached.fetchedAt
            if !force, Date.now.timeIntervalSince(cached.fetchedAt) < Self.bgmlistTTL {
                calendarTimesError = nil
                return
            }
        }
        isLoadingCalendarTimes = true
        defer { isLoadingCalendarTimes = false }
        do {
            let client = cachedBgmlistClient ?? DirectBgmlistClient()
            cachedBgmlistClient = client
            let schedule = try await client.schedule()
            try Task.checkCancellation()
            calendarAirings = schedule.airings(asOf: .now)
            calendarBgmlistEndDates = schedule.endDates()
            calendarTimesUpdatedAt = .now
            calendarTimesError = nil
            contentStore.write(CachedBgmlist(fetchedAt: .now, schedule: schedule), key: Self.bgmlistCacheKey)
        } catch is CancellationError {
            return
        } catch {
            let age = cached.map { Date.now.timeIntervalSince($0.fetchedAt) } ?? .infinity
            if age <= Self.bgmlistMaxStale, cached != nil {
                calendarTimesError = "播放时刻更新失败，已保留上次结果"
            } else {
                calendarAirings = [:]
                calendarBgmlistEndDates = [:]
                calendarTimesUpdatedAt = nil
                calendarTimesError = "播放时刻暂不可用"
            }
        }
    }

    func clearCalendarTimes() {
        calendarAirings = [:]
        calendarBgmlistEndDates = [:]
        calendarTimesUpdatedAt = nil
        calendarTimesError = nil
        contentStore.remove(Self.bgmlistCacheKey)
    }

    /// Background verification for followed ("在看") subjects appearing in the
    /// weekly calendar so finished anime are filtered from "今日追更" even on a
    /// fresh device where the user has not opened their detail pages yet.
    func verifyFollowedCalendarCompletion(
        on date: Date = .now,
        calendar: Calendar = DiscoveryPolicy.calendar,
        force: Bool = false
    ) async {
        guard !usesFixtures else { return }
        var seen = Set<String>()
        var targets: [Subject] = []
        let todayWeekday = calendar.component(.weekday, from: date)
        let tomorrowWeekday = calendar.date(byAdding: .day, value: 1, to: date)
            .map { calendar.component(.weekday, from: $0) }
        let orderedWeekdays = [todayWeekday, tomorrowWeekday].compactMap { $0 }
            + catalogDays.keys.sorted().filter { $0 != todayWeekday && $0 != tomorrowWeekday }
        for weekday in orderedWeekdays {
            for id in catalogDays[weekday] ?? [] where seen.insert(id).inserted {
                guard let subject = catalogSubjects[id], calendarIsFollowed(subject) else { continue }
                targets.append(subject)
            }
        }
        await verifyCalendarCompletion(for: targets, on: date, calendar: calendar, maxChecks: 24, force: force)
    }

    /// Background verification for a specific broadcast day selected on the
    /// Calendar screen (prioritizing followed entries first).
    func verifyCalendarDayCompletion(
        on date: Date,
        calendar: Calendar = .current,
        force: Bool = false
    ) async {
        guard !usesFixtures else { return }
        let weekday = calendar.component(.weekday, from: date)
        var seen = Set<String>()
        let rawSubjects = (catalogDays[weekday] ?? [])
            .filter { seen.insert($0).inserted }
            .compactMap { catalogSubjects[$0] }
        guard !rawSubjects.isEmpty else { return }
        let followed = rawSubjects.filter { calendarIsFollowed($0) }
        let others = rawSubjects.filter { !calendarIsFollowed($0) }
        await verifyCalendarCompletion(
            for: followed + others,
            on: date,
            calendar: calendar,
            maxChecks: 24,
            force: force
        )
    }

    /// Bounded, single-flight, silent background verifier that fetches missing
    /// Bangumi subject `totalEpisodes` and `/v0/episodes` air dates for calendar
    /// entries so finished shows whose upstream `/calendar` entry lags behind
    /// are filtered cleanly without setting detail-page failure banners.
    func verifyCalendarCompletion(
        for subjects: [Subject],
        on date: Date = .now,
        calendar: Calendar = DiscoveryPolicy.calendar,
        maxChecks: Int = 24,
        force: Bool = false
    ) async {
        guard !usesFixtures, !subjects.isEmpty else { return }
        let readIdentity = catalogReadIdentity
        let now = Date.now
        var seen = Set<String>()
        var queue: [Subject] = []
        queue.reserveCapacity(min(subjects.count, maxChecks))

        for subject in subjects where subject.isBangumiBacked && subject.bgmSubjectId > 0 {
            guard seen.insert(subject.id).inserted else { continue }
            if catalogEpisodes[subject.id]?.isEmpty != false && confirmedEmptyEpisodeSubjects[subject.id] == nil {
                _ = hydrateEpisodesFromDBIfNeeded(subject.id)
            }
            if isCalendarSubjectEnded(subject, on: date, calendar: calendar) {
                continue
            }
            let cachedEpisodes = catalogEpisodes[subject.id] ?? []
            if !force,
               subject.declaredTotalEpisodes != nil,
               CalendarCompletionPolicy.hasConfirmedEpisodeOnOrAfter(
                   episodes: cachedEpisodes,
                   date: date,
                   calendar: calendar
               ) {
                continue
            }
            let verifyKey = "\(readIdentity)|\(subject.id)"
            if !force,
               let verifiedAt = calendarCompletionVerifiedAt[verifyKey],
               now.timeIntervalSince(verifiedAt) < Self.calendarCompletionVerifyTTL {
                continue
            }
            queue.append(subject)
            if queue.count >= maxChecks { break }
        }

        guard !queue.isEmpty else { return }

        var anyChanged = false
        for start in stride(from: 0, to: queue.count, by: 3) {
            guard !Task.isCancelled, readIdentity == catalogReadIdentity else { break }
            let batch = Array(queue.dropFirst(start).prefix(3))
            let batchChanged = await withTaskGroup(of: Bool.self) { group in
                for subject in batch {
                    group.addTask {
                        await self.verifySingleCalendarSubjectCompletion(
                            subject,
                            on: date,
                            calendar: calendar,
                            readIdentity: readIdentity,
                            force: force
                        )
                    }
                }
                var updated = false
                for await result in group where result {
                    updated = true
                }
                return updated
            }
            if batchChanged { anyChanged = true }
        }

        guard !Task.isCancelled, readIdentity == catalogReadIdentity, anyChanged else { return }
        updateDiscoveryToday()
        schedulePersistCatalog()
    }

    private func verifySingleCalendarSubjectCompletion(
        _ subject: Subject,
        on date: Date,
        calendar: Calendar,
        readIdentity: String,
        force: Bool
    ) async -> Bool {
        if let active = calendarCompletionTasks[subject.id] {
            await active.value
            return false
        }
        var changed = false
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let client = self.catalogClient
            let verifyKey = "\(readIdentity)|\(subject.id)"
            let latestSubject = self.catalogSubjects[subject.id] ?? subject
            let needsSubjectDetail = latestSubject.declaredTotalEpisodes == nil
            let episodeKey = "\(readIdentity)|\(subject.id)"
            let cachedEpisodes = self.catalogEpisodes[subject.id] ?? []
            let episodesFresh = self.episodeListRefreshedAt[episodeKey].map {
                Date.now.timeIntervalSince($0) < Self.calendarCompletionVerifyTTL
            } ?? false
            let needsEpisodes = force
                || cachedEpisodes.isEmpty
                || (!episodesFresh && !CalendarCompletionPolicy.hasConfirmedEpisodeOnOrAfter(
                    episodes: cachedEpisodes,
                    date: date,
                    calendar: calendar
                ))

            guard needsSubjectDetail || needsEpisodes else {
                self.calendarCompletionVerifiedAt[verifyKey] = .now
                return
            }

            var succeeded = false
            if needsSubjectDetail {
                if let detail = try? await client.subject(latestSubject.bgmSubjectId),
                   !Task.isCancelled,
                   readIdentity == self.catalogReadIdentity {
                    succeeded = true
                    if detail.type == 2, detail.nsfw != true {
                        let before = self.catalogSubjects[subject.id]
                        self.mergeCatalog(detail)
                        if self.catalogSubjects[subject.id] != before {
                            changed = true
                        }
                    }
                }
            }

            if needsEpisodes, !Task.isCancelled, readIdentity == self.catalogReadIdentity {
                if let fetched = try? await client.episodes(latestSubject.bgmSubjectId),
                   !Task.isCancelled,
                   readIdentity == self.catalogReadIdentity {
                    succeeded = true
                    let now = Date.now
                    if self.episodeListRefreshedAt.count >= 256,
                       let oldest = self.episodeListRefreshedAt.min(by: { $0.value < $1.value })?.key {
                        self.episodeListRefreshedAt[oldest] = nil
                    }
                    self.episodeListRefreshedAt[episodeKey] = now
                    if !fetched.isEmpty {
                        let mapped = fetched.map { $0.episode(subjectID: subject.id) }
                        if self.catalogEpisodes[subject.id] != mapped {
                            self.catalogEpisodes[subject.id] = mapped
                            changed = true
                        }
                        self.catalogDB.saveEpisodes(
                            mapped,
                            for: subject.id,
                            fetchedAt: now,
                            isEmptyConfirmed: false,
                            isPinned: self.pinnedCatalogSubjectIDs.contains(subject.id)
                        )
                    }
                }
            }

            if succeeded, readIdentity == self.catalogReadIdentity {
                if self.calendarCompletionVerifiedAt.count >= 256,
                   let oldest = self.calendarCompletionVerifiedAt.min(by: { $0.value < $1.value })?.key {
                    self.calendarCompletionVerifiedAt[oldest] = nil
                }
                self.calendarCompletionVerifiedAt[verifyKey] = .now
            }
        }
        calendarCompletionTasks[subject.id] = task
        await task.value
        calendarCompletionTasks[subject.id] = nil
        return changed
    }
}
