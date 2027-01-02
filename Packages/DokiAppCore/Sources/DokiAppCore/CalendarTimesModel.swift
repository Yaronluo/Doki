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
/// completion filtering, airing displays, follow states, episode numbers, and
/// ordering once.
public struct CalendarDayEntry: Identifiable, Equatable, Sendable {
    public let subject: Subject
    public let airingDisplay: CalendarAiringDisplay?
    public let isFollowed: Bool
    public let episodeNumber: Int?
    public let isPremiere: Bool

    public var id: String { subject.id }

    public init(
        subject: Subject,
        airingDisplay: CalendarAiringDisplay?,
        isFollowed: Bool,
        episodeNumber: Int? = nil,
        isPremiere: Bool = false
    ) {
        self.subject = subject
        self.airingDisplay = airingDisplay
        self.isFollowed = isFollowed
        self.episodeNumber = episodeNumber
        self.isPremiere = isPremiere
    }
}

/// Pre-resolved airing reminder schedule slot in Beijing time (`Asia/Shanghai`).
/// Supports both `bgmlist` weekly slots and AniList-only fallback schedules, and
/// carries `premiereDate` so reminders for not-yet-premiered shows never fire a
/// week early before Episode 1 actually broadcasts.
public struct BroadcastReminderSlot: Equatable, Sendable {
    public let isoWeekday: Int
    public let hour: Int
    public let minute: Int
    public let clockTime: String
    public let premiereDate: Date?

    public init(
        isoWeekday: Int,
        hour: Int,
        minute: Int,
        clockTime: String,
        premiereDate: Date? = nil
    ) {
        self.isoWeekday = isoWeekday
        self.hour = hour
        self.minute = minute
        self.clockTime = clockTime
        self.premiereDate = premiereDate
    }

    /// Apple `Calendar` weekday (1 = Sun ... 7 = Sat).
    public var appleWeekday: Int { (isoWeekday % 7) + 1 }

    /// Chinese weekday display name (`周一` .. `周日`).
    public var weekdayName: String { DokiDate.weekdayName(appleWeekday) }

    /// When the show has not yet premiered (`premiereDate > now`), returns the
    /// exact first-airing timestamp for a one-shot notification so weekly repeats
    /// do not misfire on earlier weeks before Episode 1 airs.
    public func oneShotPremiereFireDate(after now: Date) -> Date? {
        guard let premiereDate, premiereDate > now else { return nil }
        return premiereDate
    }
}

private struct CachedBgmlist: Codable, Sendable {
    let fetchedAt: Date
    let schedule: BgmlistSchedule
    let aniList: AniListScheduleSnapshot?

    init(fetchedAt: Date, schedule: BgmlistSchedule, aniList: AniListScheduleSnapshot? = nil) {
        self.fetchedAt = fetchedAt
        self.schedule = schedule
        self.aniList = aniList
    }
}

@MainActor
public extension AppModel {
    private static let bgmlistCacheKey = "bgmlist-onair-v2"
    private static let legacyBgmlistCacheKey = "bgmlist-onair-v1"
    private static let bgmlistTTL: TimeInterval = 6 * 60 * 60
    private static let bgmlistMaxStale: TimeInterval = 48 * 60 * 60
    private static let calendarCompletionVerifyTTL: TimeInterval = 6 * 60 * 60
    private static let beijingTimeZone = TimeZone(identifier: "Asia/Shanghai")!

    private static var beijingCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = beijingTimeZone
        return cal
    }

    /// Canonical calendar used by all Broadcast views and date helpers:
    /// Beijing time (`Asia/Shanghai`) for live catalog so `NOW` marker,
    /// day boundaries, and countdowns match the displayed Beijing clocks
    /// regardless of device timezone; `.current` for local fixtures.
    var broadcastCalendar: Calendar {
        usesFixtures ? .current : Self.beijingCalendar
    }

    /// Seven-day rolling window around today. Fixtures use the demo library's
    /// reference date so the fixture episode dates and the rail stay aligned.
    var calendarWindow: [Date] {
        let calendar = broadcastCalendar
        let base = usesFixtures ? library.referenceDate : Date.now
        let today = calendar.startOfDay(for: base)
        let upper = calendarExtendedDays ? 11 : 4
        return (-2...upper).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    func normalizeCalendarSelection() {
        let calendar = broadcastCalendar
        let window = calendarWindow
        guard !window.isEmpty else { return }
        guard window.contains(where: { calendar.isDate($0, inSameDayAs: selectedCalendarDate) }) else {
            selectedCalendarDate = window[2]
            calendarFocusID = nil
            return
        }
        selectedCalendarDate = calendar.startOfDay(for: selectedCalendarDate)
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

    /// Memoized AniList episode map keyed by canonical `Subject.id`.
    func calendarAniListEpisodesBySubject() -> [String: [AniListAiringEpisode]] {
        guard let snap = calendarAniListSnapshot, !snap.episodes.isEmpty else { return [:] }
        if let cached = calendarAniListIndexCache, cached.version == derivedStateVersion {
            return cached.map
        }
        var pool: [Subject] = []
        var seen = Set<String>()
        for ids in catalogDays.values {
            for id in ids where seen.insert(id).inserted {
                if let subject = catalogSubjects[id] {
                    pool.append(subject)
                }
            }
        }
        let indexed = AniListSubjectMatcher.indexBySubject(
            episodes: snap.episodes,
            subjects: pool,
            bgmlistItems: calendarBgmlistItems
        )
        calendarAniListIndexCache = (derivedStateVersion, indexed)
        return indexed
    }

    /// Parses an ISO `"yyyy-MM-dd"` Bangumi air date in Beijing time.
    private static func parseCalendarAirDate(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.count >= 10 else { return nil }
        let prefix = String(raw.prefix(10))
        guard prefix != "0000-00-00" else { return nil }
        let parts = prefix.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]), year >= 1950,
              let month = Int(parts[1]), (1...12).contains(month),
              let day = Int(parts[2]), (1...31).contains(day) else { return nil }
        var comps = DateComponents()
        comps.calendar = beijingCalendar
        comps.timeZone = beijingTimeZone
        comps.year = year
        comps.month = month
        comps.day = day
        return comps.date
    }

    /// Authoritative premiere timestamp (Beijing time) for `subject`, unified
    /// with Detail's Bangumi + bgmlist timeline so Broadcast and Detail never
    /// disagree when AniList lists early streaming/pre-airing dates:
    /// 1. bgmlist `begin` timestamp (official JP TV broadcast, keyed by bgm ID)
    /// 2. Bangumi `subject.airDate` (`yyyy-MM-dd`)
    /// 3. AniList episode 1 `airingAt` (fallback only when neither above exists)
    func calendarEffectivePremiereDate(for subject: Subject) -> Date? {
        guard !usesFixtures, subject.isRealCatalog else { return nil }
        if let begin = calendarAirings[subject.bgmSubjectId]?.begin ?? calendarBgmlistBeginDates[subject.bgmSubjectId] {
            return begin
        }
        if let bgmAir = Self.parseCalendarAirDate(subject.airDate) {
            return bgmAir
        }
        if let ep1 = calendarAniListEpisodesBySubject()[subject.id]?.first(where: { $0.episode == 1 }) {
            return ep1.airingAt
        }
        return nil
    }

    /// Unified Beijing `"yyyy-MM-dd"` premiere date string for Detail headers
    /// and archive metadata, reconciling Bangumi's Japan 30-hour `airDate`
    /// (e.g. Sunday `25:05 JST` filed as `2027-01-03`) with `bgmlist.begin`
    /// (`2027-01-04` Monday `00:05` Beijing) so every date on Detail & Broadcast
    /// agrees to the day.
    func effectiveAirDateString(for subject: Subject) -> String? {
        guard !usesFixtures, subject.isRealCatalog else { return subject.airDate }
        let bj = Self.beijingCalendar
        if let begin = calendarAirings[subject.bgmSubjectId]?.begin ?? calendarBgmlistBeginDates[subject.bgmSubjectId] {
            let shouldUseBegin: Bool
            if let raw = Self.parseCalendarAirDate(subject.airDate) {
                let delta = bj.dateComponents([.day], from: bj.startOfDay(for: raw), to: bj.startOfDay(for: begin)).day ?? 0
                shouldUseBegin = abs(delta) <= 2
            } else {
                shouldUseBegin = true
            }
            if shouldUseBegin {
                let comps = bj.dateComponents([.year, .month, .day], from: begin)
                if let y = comps.year, let m = comps.month, let d = comps.day {
                    return String(format: "%04d-%02d-%02d", y, m, d)
                }
            }
        }
        return subject.airDate
    }

    /// Authoritative Beijing reminder slot for local notification scheduling.
    /// Prefers `bgmlist` weekly slots, falls back to AniList episode schedule,
    /// and attaches `premiereDate` when Episode 1 has not aired yet.
    func resolvedReminderSlot(
        for subject: Subject,
        now: Date = .now
    ) -> BroadcastReminderSlot? {
        guard !usesFixtures, subject.isRealCatalog else { return nil }
        guard !isCalendarSubjectEnded(subject, on: now, calendar: Self.beijingCalendar) else { return nil }
        let bj = Self.beijingCalendar
        let rawPremiere = calendarEffectivePremiereDate(for: subject)

        if let airing = activeCalendarAiring(for: subject, on: now, calendar: bj) {
            let rawMinutes = max(0, airing.sortMinutes(for: airing.weekday))
            let dayShift = rawMinutes / (24 * 60)
            let minuteOfDay = rawMinutes % (24 * 60)
            let shiftedISOWeekday = ((airing.weekday - 1 + dayShift) % 7) + 1
            let hour = minuteOfDay / 60
            let minute = minuteOfDay % 60
            let clock = String(format: "%02d:%02d", hour, minute)
            let premiereFire: Date? = {
                guard let rawPremiere else { return nil }
                // Attach exact clock when rawPremiere came from a date-only Bangumi airDate.
                if calendarAirings[subject.bgmSubjectId]?.begin == nil
                    && calendarBgmlistBeginDates[subject.bgmSubjectId] == nil {
                    var comps = bj.dateComponents([.year, .month, .day], from: rawPremiere)
                    comps.calendar = bj
                    comps.timeZone = Self.beijingTimeZone
                    comps.hour = hour
                    comps.minute = minute
                    return comps.date ?? rawPremiere
                }
                return rawPremiere
            }()
            return BroadcastReminderSlot(
                isoWeekday: shiftedISOWeekday,
                hour: hour,
                minute: minute,
                clockTime: clock,
                premiereDate: premiereFire
            )
        }

        if let eps = calendarAniListEpisodesBySubject()[subject.id], !eps.isEmpty {
            let chosen = eps.first(where: { $0.airingAt > now }) ?? eps.last
            if let ep = chosen {
                let comps = bj.dateComponents([.hour, .minute], from: ep.airingAt)
                let isoWeekday = Self.calendarWeekday(for: ep.airingAt, calendar: bj)
                let hour = comps.hour ?? 0
                let minute = comps.minute ?? 0
                let clock = String(format: "%02d:%02d", hour, minute)
                let premiereFire: Date? = {
                    if let rawPremiere, rawPremiere > now {
                        if ep.episode == 1, bj.isDate(ep.airingAt, inSameDayAs: rawPremiere) {
                            return ep.airingAt
                        }
                        return rawPremiere
                    }
                    return ep.episode == 1 && ep.airingAt > now ? ep.airingAt : nil
                }()
                return BroadcastReminderSlot(
                    isoWeekday: isoWeekday,
                    hour: hour,
                    minute: minute,
                    clockTime: clock,
                    premiereDate: premiereFire
                )
            }
        }
        return nil
    }

    /// Whether `day` is strictly before the show's authoritative premiere day in
    /// Beijing natural-day calendar (`00:00–23:59`).
    func isCalendarSubjectNotYetPremiered(
        _ subject: Subject,
        on day: Date,
        calendar: Calendar = .current
    ) -> Bool {
        guard !usesFixtures, subject.isRealCatalog else { return false }
        guard let premiere = calendarEffectivePremiereDate(for: subject) else { return false }
        let bj = Self.beijingCalendar
        let targetStart = bj.startOfDay(for: day)
        let premiereStart = bj.startOfDay(for: premiere)
        return targetStart < premiereStart
    }

    /// Resolves the exact subjects airing on natural Beijing day `day` (`00:00–23:59`):
    /// - Strictly excludes ended shows and not-yet-premiered seasonal shows.
    /// - Re-buckets shows by authoritative Beijing broadcast day:
    ///   1. bgmlist Beijing weekday (`onair` + seasonal archive — unified with Detail's official broadcast schedule)
    ///   2. AniList exact episode schedule (fallback for shows without bgmlist slots, hiatus-aware within its window)
    ///   3. Bangumi `/calendar` weekday fallback (for CN/Western/unmatched classics)
    func resolvedCalendarSubjects(on day: Date, calendar: Calendar = .current) -> [Subject] {
        let bj = Self.beijingCalendar
        let targetAppleWeekday = bj.component(.weekday, from: day)
        let targetISOWeekday = Self.calendarWeekday(for: day, calendar: bj)
        let aniListSnap = calendarAniListSnapshot
        let aniListCoversDay = aniListSnap?.covers(day: day, timeZone: Self.beijingTimeZone) ?? false
        let aniListBySubject = calendarAniListEpisodesBySubject()

        // Collect all unique calendar subjects, preserving target-day Bangumi ordering first.
        var orderedPool: [Subject] = []
        var seen = Set<String>()
        let weekdayOrder = [targetAppleWeekday] + catalogDays.keys.sorted().filter { $0 != targetAppleWeekday }
        let targetDayBangumiIDs = Set(catalogDays[targetAppleWeekday] ?? [])

        for wd in weekdayOrder {
            for id in catalogDays[wd] ?? [] where seen.insert(id).inserted {
                if let subject = catalogSubjects[id] {
                    orderedPool.append(subject)
                }
            }
        }

        return orderedPool.filter { subject in
            guard !isCalendarSubjectEnded(subject, on: day, calendar: calendar) else { return false }
            guard !isCalendarSubjectNotYetPremiered(subject, on: day, calendar: calendar) else { return false }

            // Priority 1: bgmlist Beijing natural-day weekday (official JP TV broadcast, synced with Detail)
            if let airing = calendarAirings[subject.bgmSubjectId], !airing.isEnded {
                return airing.weekday == targetISOWeekday
            }

            // Priority 2: AniList exact episode fallback (for shows without bgmlist coverage)
            if let eps = aniListBySubject[subject.id], !eps.isEmpty {
                if eps.contains(where: { bj.isDate($0.airingAt, inSameDayAs: day) }) {
                    return true
                }
                if aniListCoversDay {
                    return false
                }
            }

            // Priority 3: Bangumi /calendar weekday fallback
            return targetDayBangumiIDs.contains(subject.id)
        }
    }

    /// Matching AniList episode airing on `day` (Beijing natural day), if available.
    private func aniListEpisode(for subject: Subject, on day: Date) -> AniListAiringEpisode? {
        guard !usesFixtures else { return nil }
        let bj = Self.beijingCalendar
        return calendarAniListEpisodesBySubject()[subject.id]?
            .first(where: { bj.isDate($0.airingAt, inSameDayAs: day) })
    }

    /// Authoritative Beijing broadcast timestamp for an individual episode,
    /// reconciling Bangumi's Japan 30-hour date-only `airdate` (e.g. Sunday
    /// `25:05 JST` filed as Sunday) with `bgmlist`'s exact UTC->Beijing clock
    /// (`Monday 00:05`). Returns `(date, hasExactClock)`.
    func effectiveEpisodeAirDateResolution(
        _ episode: Episode,
        for subject: Subject
    ) -> (date: Date?, hasExactClock: Bool) {
        guard !usesFixtures, subject.isRealCatalog else {
            return (episode.airDate, false)
        }
        let bj = Self.beijingCalendar
        let isFirstEpisode = episode.number == 1 || episode.sort == 1
        if isFirstEpisode,
           let begin = calendarAirings[subject.bgmSubjectId]?.begin
            ?? calendarBgmlistBeginDates[subject.bgmSubjectId] {
            if let raw = episode.airDate {
                let rawStart = bj.startOfDay(for: raw)
                let beginStart = bj.startOfDay(for: begin)
                let delta = bj.dateComponents([.day], from: rawStart, to: beginStart).day ?? 0
                if abs(delta) <= 2 {
                    return (begin, true)
                }
            } else {
                return (begin, true)
            }
        }
        guard let raw = episode.airDate else { return (nil, false) }
        if let airing = calendarAirings[subject.bgmSubjectId], !airing.isEnded {
            let rawStart = bj.startOfDay(for: raw)
            let rawWeekday = Self.calendarWeekday(for: rawStart, calendar: bj)
            let minutes = airing.sortMinutes(for: airing.weekday)
            let hour = minutes / 60
            let minute = minutes % 60
            // Japanese 24:00-29:59 JST airs on the next natural morning (00:00-05:59) in Beijing.
            if (rawWeekday % 7) + 1 == airing.weekday, minutes < 6 * 60,
               let shiftedDay = bj.date(byAdding: .day, value: 1, to: rawStart) {
                var comps = bj.dateComponents([.year, .month, .day], from: shiftedDay)
                comps.calendar = bj
                comps.timeZone = Self.beijingTimeZone
                comps.hour = hour
                comps.minute = minute
                if let exact = comps.date {
                    return (exact, true)
                }
            } else if rawWeekday == airing.weekday {
                var comps = bj.dateComponents([.year, .month, .day], from: rawStart)
                comps.calendar = bj
                comps.timeZone = Self.beijingTimeZone
                comps.hour = hour
                comps.minute = minute
                if let exact = comps.date {
                    return (exact, true)
                }
            }
        }
        return (raw, false)
    }

    func effectiveEpisodeAirDate(_ episode: Episode, for subject: Subject) -> Date? {
        effectiveEpisodeAirDateResolution(episode, for: subject).date
    }

    /// Resolves episode number on `day`:
    /// 1. Same-day Bangumi cached episode air date aligned to Beijing clock (100% consistent with Detail)
    /// 2. Premiere day (`day == effectivePremiereDate`) -> Episode 1
    /// 3. Same-day AniList episode number (enhances ongoing long-running series such as Conan)
    private func resolvedEpisodeInfo(
        for subject: Subject,
        on day: Date,
        aniListEp: AniListAiringEpisode?
    ) -> (episodeNumber: Int?, isPremiere: Bool) {
        let bj = Self.beijingCalendar
        let isPremiereDay: Bool = {
            guard let premiere = calendarEffectivePremiereDate(for: subject) else { return false }
            return bj.isDate(day, inSameDayAs: premiere)
        }()
        if let eps = catalogEpisodes[subject.id], !eps.isEmpty {
            if let matched = eps.first(where: { ep in
                guard ep.number > 0, let airDate = effectiveEpisodeAirDate(ep, for: subject) else { return false }
                return bj.isDate(airDate, inSameDayAs: day)
            }) {
                return (matched.number, matched.number == 1 || isPremiereDay)
            }
        }
        if isPremiereDay {
            return (1, true)
        }
        if let aniListEp {
            return (aniListEp.episode, aniListEp.episode == 1)
        }
        return (nil, false)
    }

    func calendarAiringDisplay(for subject: Subject, on date: Date, calendar: Calendar = .current) -> CalendarAiringDisplay? {
        let bj = Self.beijingCalendar
        let isToday = bj.isDateInToday(date)
        let nowComponents = bj.dateComponents([.hour, .minute], from: .now)
        let nowMinutes = (nowComponents.hour ?? 0) * 60 + (nowComponents.minute ?? 0)
        if usesFixtures {
            guard let entry = library.airingEntries(on: date).first(where: { $0.subject.id == subject.id }) else {
                return nil
            }
            let components = calendar.dateComponents([.hour, .minute], from: entry.airDate)
            let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            let time = String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
            let prefix = calendar.isDateInToday(date) ? (minutes <= nowMinutes ? "已播 " : "稍后 ") : ""
            return CalendarAiringDisplay(shortLabel: prefix + time, label: "\(prefix)\(time) 播出", sortMinutes: minutes)
        }
        if let airing = activeCalendarAiring(for: subject, on: date, calendar: calendar) {
            let weekday = Self.calendarWeekday(for: date, calendar: bj)
            let baseShort = airing.shortLabel(for: weekday)
            let mins = airing.sortMinutes(for: weekday)
            let prefix = (isToday && !baseShort.isEmpty) ? (mins <= nowMinutes ? "已播 " : "稍后 ") : ""
            return CalendarAiringDisplay(
                shortLabel: prefix + baseShort,
                label: prefix + airing.label(for: weekday),
                sortMinutes: mins
            )
        }
        if let aniEp = aniListEpisode(for: subject, on: date) {
            let comps = bj.dateComponents([.hour, .minute], from: aniEp.airingAt)
            let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
            let time = String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
            let prefix = isToday ? (minutes <= nowMinutes ? "已播 " : "稍后 ") : ""
            return CalendarAiringDisplay(shortLabel: prefix + time, label: "\(prefix)\(time) 播出", sortMinutes: minutes)
        }
        return nil
    }

    /// Single-pass time-first ordering with pre-resolved airing displays,
    /// episode numbers, premiere flags, and follow states.
    func calendarSortedDayEntries(on date: Date, calendar: Calendar = .current) -> [CalendarDayEntry] {
        let bj = Self.beijingCalendar
        let isToday = usesFixtures ? calendar.isDateInToday(date) : bj.isDateInToday(date)
        let nowComponents = (usesFixtures ? calendar : bj).dateComponents([.hour, .minute], from: .now)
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
            let weekday = Self.calendarWeekday(for: date, calendar: bj)
            entries = subjects.map { subject in
                let aniEp = aniListEpisode(for: subject, on: date)
                let epInfo = resolvedEpisodeInfo(for: subject, on: date, aniListEp: aniEp)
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
                } else if let aniEp {
                    let comps = bj.dateComponents([.hour, .minute], from: aniEp.airingAt)
                    let mins = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
                    let time = String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
                    let prefix = isToday ? (mins <= nowMinutes ? "已播 " : "稍后 ") : ""
                    display = CalendarAiringDisplay(
                        shortLabel: prefix + time,
                        label: "\(prefix)\(time) 播出",
                        sortMinutes: mins
                    )
                } else {
                    display = nil
                }
                return CalendarDayEntry(
                    subject: subject,
                    airingDisplay: display,
                    isFollowed: resolvedFollowState(for: subject.id) == .watching,
                    episodeNumber: epInfo.episodeNumber,
                    isPremiere: epInfo.isPremiere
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

    /// Upcoming seasonal premieres strictly after `max(referenceToday, day)`
    /// (within the next 45 days), sorted chronologically with exact Beijing
    /// premiere date & clock. Relative labels (`明天`/`后天`/`N天后`) are always
    /// anchored to real Beijing today (`referenceToday`), never `selectedDay`.
    func calendarUpcomingPremieres(
        after day: Date,
        referenceToday: Date = .now,
        limit: Int = 24
    ) -> [BroadcastUpcomingPremiere] {
        guard !usesFixtures else { return [] }
        let bj = Self.beijingCalendar
        let todayStart = bj.startOfDay(for: referenceToday)
        let selectedStart = bj.startOfDay(for: day)
        let filterAfterStart = max(todayStart, selectedStart)
        guard let maxStart = bj.date(byAdding: .day, value: 45, to: filterAfterStart) else { return [] }
        let aniListBySubject = calendarAniListEpisodesBySubject()

        var seen = Set<String>()
        var results: [BroadcastUpcomingPremiere] = []
        for ids in catalogDays.values {
            for id in ids where seen.insert(id).inserted {
                guard let subject = catalogSubjects[id],
                      subject.isRealCatalog,
                      let premiere = calendarEffectivePremiereDate(for: subject) else { continue }
                let premiereStart = bj.startOfDay(for: premiere)
                guard premiereStart > filterAfterStart, premiereStart <= maxStart else { continue }
                guard !isCalendarSubjectEnded(subject, on: premiereStart, calendar: bj) else { continue }

                let daysUntil = max(1, bj.dateComponents([.day], from: todayStart, to: premiereStart).day ?? 1)
                let clockText: String? = {
                    if let airing = calendarAirings[subject.bgmSubjectId], !airing.isEnded {
                        return airing.clockTime
                    }
                    if let ep1 = aniListBySubject[subject.id]?.first(where: { $0.episode == 1 }) {
                        let c = bj.dateComponents([.hour, .minute], from: ep1.airingAt)
                        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
                    }
                    return nil
                }()

                let comps = bj.dateComponents([.month, .day, .weekday], from: premiereStart)
                let month = comps.month ?? 1
                let dayNum = comps.day ?? 1
                let wdName = DokiDate.weekdayName(comps.weekday ?? 1)
                let dateLabel: String
                switch daysUntil {
                case 1:
                    dateLabel = "明天 · \(month)月\(dayNum)日"
                case 2:
                    dateLabel = "后天 · \(month)月\(dayNum)日"
                default:
                    dateLabel = "\(month)月\(dayNum)日 \(wdName)"
                }

                results.append(
                    BroadcastUpcomingPremiere(
                        subject: subject,
                        premiereDate: premiere,
                        clockText: clockText,
                        dateLabel: dateLabel,
                        daysUntil: daysUntil,
                        isFollowed: resolvedFollowState(for: subject.id) == .watching
                    )
                )
            }
        }

        let sorted = results.sorted { lhs, rhs in
            if lhs.daysUntil != rhs.daysUntil { return lhs.daysUntil < rhs.daysUntil }
            if lhs.isFollowed != rhs.isFollowed { return lhs.isFollowed }
            if (lhs.clockText != nil) != (rhs.clockText != nil) { return lhs.clockText != nil }
            if let lc = lhs.clockText, let rc = rhs.clockText, lc != rc { return lc < rc }
            let lr = lhs.subject.rating ?? 0
            let rr = rhs.subject.rating ?? 0
            if lr != rr { return lr > rr }
            return lhs.subject.title.localizedStandardCompare(rhs.subject.title) == .orderedAscending
        }
        return Array(sorted.prefix(max(0, limit)))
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
        let calendar = broadcastCalendar
        let today = calendar.startOfDay(for: usesFixtures ? library.referenceDate : Date.now)
        if calendar.isDate(date, inSameDayAs: today) { return "今天" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
           calendar.isDate(date, inSameDayAs: tomorrow) { return "明天" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
           calendar.isDate(date, inSameDayAs: yesterday) { return "昨天" }
        return DokiDate.weekdayName(calendar.component(.weekday, from: date))
    }

    func calendarDayDescriptor(for date: Date) -> String {
        let calendar = broadcastCalendar
        return "\(calendarRelativePrefix(for: date)) · \(DokiDate.shortDate(date)) \(DokiDate.weekdayName(calendar.component(.weekday, from: date)))"
    }

    static func calendarWeekday(for date: Date, calendar: Calendar = .current) -> Int {
        ((calendar.component(.weekday, from: date) + 5) % 7) + 1
    }

    /// Synchronously restores cached bgmlist (onair + seasonal archive) clocks,
    /// begin/end timestamps, and AniList per-episode snapshot on cold launch.
    /// Legacy v1 caches hydrate display values immediately but leave
    /// `calendarTimesUpdatedAt` nil so the first load upgrades to v2.
    func restoreCalendarTimes() {
        guard !usesFixtures else { return }
        if let cachedV2: CachedBgmlist = contentStore.read(Self.bgmlistCacheKey)
            .flatMap({ try? JSONDecoder().decode(CachedBgmlist.self, from: $0) }) {
            let age = Date.now.timeIntervalSince(cachedV2.fetchedAt)
            if age >= 0, age <= Self.bgmlistMaxStale {
                applyCalendarSchedulePayload(cachedV2.schedule, aniList: cachedV2.aniList, updatedAt: cachedV2.fetchedAt)
                return
            }
        }
        if let legacy: CachedBgmlist = contentStore.read(Self.legacyBgmlistCacheKey)
            .flatMap({ try? JSONDecoder().decode(CachedBgmlist.self, from: $0) }) {
            let age = Date.now.timeIntervalSince(legacy.fetchedAt)
            if age >= 0, age <= Self.bgmlistMaxStale {
                applyCalendarSchedulePayload(legacy.schedule, aniList: nil, updatedAt: nil)
            }
        }
    }

    private func applyCalendarSchedulePayload(
        _ schedule: BgmlistSchedule,
        aniList: AniListScheduleSnapshot?,
        updatedAt: Date?
    ) {
        calendarAirings = schedule.airings(asOf: .now)
        calendarBgmlistBeginDates = schedule.beginDates()
        calendarBgmlistEndDates = schedule.endDates()
        calendarBgmlistItems = schedule.items
        if let aniList {
            calendarAniListSnapshot = aniList
        }
        calendarAniListIndexCache = nil
        calendarTimesUpdatedAt = updatedAt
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
        // Fast path: already loaded v2 in memory and still within TTL — skip disk I/O
        // and avoid redundant @Observable broadcasts on tab switches.
        if !force,
           !calendarAirings.isEmpty,
           let updatedAt = calendarTimesUpdatedAt,
           Date.now.timeIntervalSince(updatedAt) < Self.bgmlistTTL {
            if calendarTimesError != nil { calendarTimesError = nil }
            return
        }
        let cachedV2: CachedBgmlist? = contentStore.read(Self.bgmlistCacheKey)
            .flatMap { try? JSONDecoder().decode(CachedBgmlist.self, from: $0) }
        if let cachedV2 {
            applyCalendarSchedulePayload(cachedV2.schedule, aniList: cachedV2.aniList, updatedAt: cachedV2.fetchedAt)
            if !force, Date.now.timeIntervalSince(cachedV2.fetchedAt) < Self.bgmlistTTL {
                calendarTimesError = nil
                return
            }
        }
        let cached = cachedV2 ?? contentStore.read(Self.legacyBgmlistCacheKey)
            .flatMap { try? JSONDecoder().decode(CachedBgmlist.self, from: $0) }
        isLoadingCalendarTimes = true
        defer { isLoadingCalendarTimes = false }

        let bgmlistClient = cachedBgmlistClient ?? DirectBgmlistClient()
        cachedBgmlistClient = bgmlistClient
        let aniListClient = cachedAniListScheduleClient ?? DirectAniListScheduleClient()
        cachedAniListScheduleClient = aniListClient

        let now = Date.now
        let windowStart = now.addingTimeInterval(-3 * 24 * 60 * 60)
        let windowEnd = now.addingTimeInterval(18 * 24 * 60 * 60)

        async let bgmlistTask: Result<BgmlistSchedule, any Error> = {
            do {
                return .success(try await bgmlistClient.fullSchedule(asOf: now))
            } catch {
                return .failure(error)
            }
        }()
        async let aniListTask: AniListScheduleSnapshot? = try? await aniListClient.schedule(
            from: windowStart,
            to: windowEnd,
            maxPages: 5
        )

        let bgmlistResult = await bgmlistTask
        let aniListSnapshot = await aniListTask
        guard !Task.isCancelled else { return }

        switch bgmlistResult {
        case .success(let schedule):
            let effectiveAniList = aniListSnapshot ?? cached?.aniList
            applyCalendarSchedulePayload(schedule, aniList: effectiveAniList, updatedAt: .now)
            calendarTimesError = nil
            contentStore.write(
                CachedBgmlist(fetchedAt: .now, schedule: schedule, aniList: effectiveAniList),
                key: Self.bgmlistCacheKey
            )
            updateDiscoveryToday()
        case .failure:
            if let aniListSnapshot {
                calendarAniListSnapshot = aniListSnapshot
                calendarAniListIndexCache = nil
                calendarTimesUpdatedAt = .now
                calendarTimesError = nil
                updateDiscoveryToday()
                return
            }
            let age = cached.map { Date.now.timeIntervalSince($0.fetchedAt) } ?? .infinity
            if age <= Self.bgmlistMaxStale, cached != nil {
                calendarTimesError = "播放时刻更新失败，已保留上次结果"
            } else {
                calendarAirings = [:]
                calendarBgmlistBeginDates = [:]
                calendarBgmlistEndDates = [:]
                calendarBgmlistItems = []
                calendarAniListSnapshot = nil
                calendarAniListIndexCache = nil
                calendarTimesUpdatedAt = nil
                calendarTimesError = "播放时刻暂不可用"
            }
        }
    }

    func clearCalendarTimes() {
        calendarAirings = [:]
        calendarBgmlistBeginDates = [:]
        calendarBgmlistEndDates = [:]
        calendarBgmlistItems = []
        calendarAniListSnapshot = nil
        calendarAniListIndexCache = nil
        calendarTimesUpdatedAt = nil
        calendarTimesError = nil
        contentStore.remove(Self.bgmlistCacheKey)
        contentStore.remove(Self.legacyBgmlistCacheKey)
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
    /// Calendar screen (prioritizing followed entries first). Includes both
    /// natural-day re-bucketed subjects (`resolvedCalendarSubjects`) and raw
    /// Bangumi weekday entries so cross-day re-bucketed shows are never missed.
    func verifyCalendarDayCompletion(
        on date: Date,
        calendar: Calendar? = nil,
        force: Bool = false
    ) async {
        guard !usesFixtures else { return }
        let cal = calendar ?? broadcastCalendar
        let weekday = cal.component(.weekday, from: date)
        var seen = Set<String>()
        var combined: [Subject] = []
        for subject in resolvedCalendarSubjects(on: date, calendar: cal) {
            if seen.insert(subject.id).inserted {
                combined.append(subject)
            }
        }
        for id in catalogDays[weekday] ?? [] where seen.insert(id).inserted {
            if let subject = catalogSubjects[id] {
                combined.append(subject)
            }
        }
        guard !combined.isEmpty else { return }
        let followed = combined.filter { calendarIsFollowed($0) }
        let others = combined.filter { !calendarIsFollowed($0) }
        await verifyCalendarCompletion(
            for: followed + others,
            on: date,
            calendar: cal,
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
