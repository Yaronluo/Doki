import XCTest
import Foundation
import DokiCore
@testable import Doki
@testable import DokiAppCore

@MainActor
final class CalendarTimesModelTests: XCTestCase {
    private func fixtureModel() -> AppModel {
        let app = AppModel(defaults: UserDefaults(suiteName: "doki.calendar.\(UUID().uuidString)")!)
        app.usesFixtures = true
        app.selectedCalendarDate = Calendar.current.startOfDay(for: app.library.referenceDate)
        return app
    }

    func testFixtureWindowHasSevenDaysAndTimesSortAscending() throws {
        let app = fixtureModel()
        defer { app.contentStore.clear() }
        XCTAssertEqual(app.calendarWindow.count, 7)
        XCTAssertTrue(app.calendarWindow.contains { Calendar.current.isDate($0, inSameDayAs: app.selectedCalendarDate) })
        let subjects = app.calendarSortedSubjects(on: app.selectedCalendarDate)
        XCTAssertFalse(subjects.isEmpty)
        let displays = subjects.compactMap { app.calendarAiringDisplay(for: $0, on: app.selectedCalendarDate) }
        XCTAssertFalse(displays.isEmpty)
        XCTAssertEqual(displays.map(\.sortMinutes), displays.map(\.sortMinutes).sorted())
        XCTAssertTrue(displays.allSatisfy { $0.label.hasSuffix("播出") })
        let stats = app.calendarWindowStats()
        XCTAssertGreaterThan(stats.total, 0)
        XCTAssertGreaterThanOrEqual(stats.followed, 0)
    }

    func testBgmlistLabelUsesBeijingClockAndActualWeekdayAfterMidnight() throws {
        let app = fixtureModel()
        app.usesFixtures = false
        let subject = try XCTUnwrap(app.library.subjects.first)
        let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 8)))
        app.selectedCalendarDate = date
        let sundayAnchor = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-08T07:30:00Z"))
        app.calendarAirings[subject.bgmSubjectId] = BgmlistAiring(anchor: sundayAnchor)
        let sunday = try XCTUnwrap(app.calendarAiringDisplay(for: subject, on: date))
        XCTAssertEqual(sunday.label, "15:30 播出")
        XCTAssertEqual(sunday.shortLabel, "15:30")
        XCTAssertEqual(sunday.sortMinutes, 15 * 60 + 30)

        let mondayAnchor = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-08T16:15:00Z"))
        app.calendarAirings[subject.bgmSubjectId] = BgmlistAiring(anchor: mondayAnchor)
        let monday = try XCTUnwrap(app.calendarAiringDisplay(for: subject, on: date))
        XCTAssertEqual(monday.label, "周一 00:15 播出")
        XCTAssertEqual(monday.shortLabel, "周一 00:15")
        XCTAssertEqual(monday.sortMinutes, 24 * 60 + 15)
        defer { app.contentStore.clear() }
    }

    func testTVBroadcastCinemaLogicDaypartsCountdownLineupAndStageSelection() throws {
        XCTAssertEqual(TVBroadcastCinemaLogic.daypart(forSortMinutes: 10 * 60), .afternoon)
        XCTAssertEqual(TVBroadcastCinemaLogic.daypart(forSortMinutes: 18 * 60), .evening)
        XCTAssertEqual(TVBroadcastCinemaLogic.daypart(forSortMinutes: 21 * 60 + 30), .primeTime)
        XCTAssertEqual(TVBroadcastCinemaLogic.daypart(forSortMinutes: 23 * 60 + 30), .lateNight)
        XCTAssertEqual(TVBroadcastCinemaLogic.daypart(forSortMinutes: 30), .lateNight)
        XCTAssertEqual(TVBroadcastCinemaLogic.daypart(forSortMinutes: nil), .unknown)

        let calendar = Calendar.current
        let now = calendar.date(bySettingHour: 21, minute: 0, second: 0, of: .now)!
        let live = CalendarAiringDisplay(shortLabel: "已播 20:50", label: "已播 20:50 播出", sortMinutes: 20 * 60 + 50)
        let imminent = CalendarAiringDisplay(shortLabel: "稍后 21:25", label: "稍后 21:25 播出", sortMinutes: 21 * 60 + 25)
        let upcoming = CalendarAiringDisplay(shortLabel: "稍后 23:30", label: "稍后 23:30 播出", sortMinutes: 23 * 60 + 30)
        let aired = CalendarAiringDisplay(shortLabel: "已播 10:00", label: "已播 10:00 播出", sortMinutes: 10 * 60)

        XCTAssertEqual(TVBroadcastCinemaLogic.countdown(for: live, isToday: true, now: now), .airingNow)
        XCTAssertEqual(TVBroadcastCinemaLogic.countdown(for: imminent, isToday: true, now: now), .imminent(minutes: 25))
        XCTAssertEqual(TVBroadcastCinemaLogic.countdown(for: upcoming, isToday: true, now: now), .upcoming(hours: 2, minutes: 30))
        XCTAssertEqual(TVBroadcastCinemaLogic.countdown(for: aired, isToday: true, now: now), .aired)
        XCTAssertEqual(TVBroadcastCinemaLogic.countdown(for: imminent, isToday: false, now: now), .scheduled(clock: "21:25"))

        let library = DemoLibrary()
        let subjects = Array(library.subjects.prefix(4))
        let displays: [String: CalendarAiringDisplay] = [
            subjects[0].id: aired,
            subjects[1].id: imminent,
            subjects[2].id: upcoming,
            subjects[3].id: live
        ]
        let lineup = TVBroadcastCinemaLogic.splitLineup(
            subjects: subjects,
            isToday: true,
            now: now,
            maxFeatured: 2,
            isFollowed: { $0.id == subjects[2].id },
            airingDisplay: { displays[$0.id] }
        )
        XCTAssertEqual(lineup.featured.count, 2)
        XCTAssertEqual(lineup.archive.count, 2)
        XCTAssertTrue(lineup.featured.contains(where: { $0.id == subjects[2].id }), "Followed show should enter featured widescreen shelf")
        XCTAssertEqual(Set(lineup.featured.map(\.id)).intersection(Set(lineup.archive.map(\.id))), [], "Featured and archive must not duplicate IDs")

        // Stage follows explicit poster focus, otherwise falls back to frontier/followed
        let focusedStage = TVBroadcastCinemaLogic.stageSubject(
            focusedPosterID: CalendarView.posterID(for: subjects[0]),
            lineup: lineup,
            isToday: true,
            now: now,
            isFollowed: { $0.id == subjects[2].id },
            airingDisplay: { displays[$0.id] }
        )
        XCTAssertEqual(focusedStage?.id, subjects[0].id)
    }
}
