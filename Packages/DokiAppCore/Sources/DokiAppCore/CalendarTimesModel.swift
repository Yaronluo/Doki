import Foundation
import DokiCore

/// A resolved presentation value for one subject on one broadcast day.
/// `shortLabel` is used on the poster; `label` is used in the stage.
public struct CalendarAiringDisplay: Equatable, Sendable {
    public let shortLabel: String
    public let label: String
    public let sortMinutes: Int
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
        guard let airing = calendarAirings[subject.bgmSubjectId] else { return nil }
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

    /// Time-first ordering: known slots ascending, then followed subjects,
    /// then title. Unknown slots stay at the end and are never synthesized.
    func calendarSortedSubjects(on date: Date, calendar: Calendar = .current) -> [Subject] {
        let subjects = calendarSubjects(for: date)
        let keyed: [(subject: Subject, sortMinutes: Int?, followed: Bool)] = subjects.map { subject in
            let display = calendarAiringDisplay(for: subject, on: date, calendar: calendar)
            return (subject, display?.sortMinutes, calendarIsFollowed(subject))
        }
        return keyed.sorted { lhs, rhs in
            switch (lhs.sortMinutes, rhs.sortMinutes) {
            case let (left?, right?):
                if left != right { return left < right }
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                break
            }
            if lhs.followed != rhs.followed { return lhs.followed }
            return lhs.subject.title.localizedStandardCompare(rhs.subject.title) == .orderedAscending
        }.map(\.subject)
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
                calendarTimesUpdatedAt = nil
                calendarTimesError = "播放时刻暂不可用"
            }
        }
    }

    func clearCalendarTimes() {
        calendarAirings = [:]
        calendarTimesUpdatedAt = nil
        calendarTimesError = nil
        contentStore.remove(Self.bgmlistCacheKey)
    }
}
