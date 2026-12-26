import Foundation
import Testing
@testable import DokiAppCore
import DokiCore

@MainActor
@Suite("Calendar watching filter")
struct CalendarWatchlistTests {
    private func makeModel(fixtures: Bool = false) -> (suiteName: String, defaults: UserDefaults, model: AppModel) {
        let suiteName = "com.doki.appcore.watchlist.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let env = PlatformEnvironment.testing(credentials: InMemoryCredentialStore())
        let model = AppModel(defaults: defaults, environment: env)
        model.usesFixtures = fixtures
        model.catalogSubjects = [:]
        model.catalogDays = [:]
        model.catalogPicks = []
        model.catalogPopular = []
        model.accountCollectionIDs = []
        model.accountCollectionTypes = [:]
        model.followOverrides = [:]
        return (suiteName, defaults, model)
    }

    private func makeSubject(id: Int, title: String, weekday: Int, broadcastTime: String = "20:00") -> Subject {
        Subject(
            id: "bgm-\(id)",
            bgmSubjectId: id,
            title: title,
            originalTitle: "Show \(id)",
            tagline: "",
            synopsis: "",
            year: 2026,
            season: "TV",
            genres: ["日常"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "8BB8C8",
            rating: 7.5,
            totalEpisodes: 12,
            weekday: weekday,
            broadcastTime: broadcastTime,
            followState: .planned,
            updateState: .scheduled,
            isSeasonPick: false
        )
    }

    @Test func calendarIsFollowedOnlyMatchesWatchingAcrossBangumiCollectionTypes() {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer { defaults.removePersistentDomain(forName: suite) }

        let weekday = DiscoveryPolicy.calendar.component(.weekday, from: .now)
        let subjects = (101...105).map { makeSubject(id: $0, title: "番剧 \($0)", weekday: weekday) }
        for subject in subjects {
            model.catalogSubjects[subject.id] = subject
        }
        model.catalogDays[weekday] = subjects.map(\.id)

        // Bangumi types: 1=想看, 2=看过, 3=在看, 4=搁置, 5=抛弃
        let types: [String: Int] = [
            "bgm-101": 1,
            "bgm-102": 2,
            "bgm-103": 3,
            "bgm-104": 4,
            "bgm-105": 5,
        ]
        model.accountCollectionTypes = types
        model.accountCollectionIDs = Set(types.keys)
        model.applyAccountCollectionTypes()

        #expect(!model.calendarIsFollowed(subjects[0]), "想看 must not count as watching")
        #expect(!model.calendarIsFollowed(subjects[1]), "看过 must not count as watching")
        #expect(model.calendarIsFollowed(subjects[2]), "在看 must count as watching")
        #expect(!model.calendarIsFollowed(subjects[3]), "搁置 must not count as watching")
        #expect(!model.calendarIsFollowed(subjects[4]), "抛弃 must not count as watching")

        // Library collection semantics stay intact: all five remain collected,
        // while only the watching entry is classified under 在看.
        #expect(model.allFollowedSubjects.count == 5)
        #expect(model.filteredSubjects(for: .watching).map(\.id) == ["bgm-103"])
        #expect(model.calendarWindowStats().followed == 1)
    }

    @Test func calendarIsFollowedReflectsLocalOverridesImmediately() {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer { defaults.removePersistentDomain(forName: suite) }

        let weekday = DiscoveryPolicy.calendar.component(.weekday, from: .now)
        let planned = makeSubject(id: 201, title: "想看番", weekday: weekday)
        let watching = makeSubject(id: 202, title: "在看番", weekday: weekday)
        model.catalogSubjects[planned.id] = planned
        model.catalogSubjects[watching.id] = watching
        model.catalogDays[weekday] = [planned.id, watching.id]
        model.accountCollectionTypes = [planned.id: 1, watching.id: 3]
        model.accountCollectionIDs = [planned.id, watching.id]

        // Local pending changes take precedence before Bangumi acknowledges them.
        model.followOverrides[planned.id] = .watching
        #expect(model.calendarIsFollowed(planned))

        model.followOverrides[watching.id] = .planned
        #expect(!model.calendarIsFollowed(watching))

        // Removing the local override falls back to the synced Bangumi types.
        model.followOverrides.removeValue(forKey: planned.id)
        model.followOverrides.removeValue(forKey: watching.id)
        #expect(!model.calendarIsFollowed(planned))
        #expect(model.calendarIsFollowed(watching))
    }

    @Test func discoverSchedulePersonalRailOnlyUsesWatchingSubjects() {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }

        let calendar = DiscoveryPolicy.calendar
        let todayWeekday = calendar.component(.weekday, from: .now)
        let tomorrowDate = calendar.date(byAdding: .day, value: 1, to: .now) ?? .now
        let tomorrowWeekday = calendar.component(.weekday, from: tomorrowDate)

        let plannedToday = makeSubject(id: 301, title: "今日想看", weekday: todayWeekday)
        let watchingToday = makeSubject(id: 302, title: "今日在看", weekday: todayWeekday)
        let plannedTomorrow = makeSubject(id: 303, title: "明日想看", weekday: tomorrowWeekday)

        for subject in [plannedToday, watchingToday, plannedTomorrow] {
            model.catalogSubjects[subject.id] = subject
        }
        model.catalogDays[todayWeekday] = [plannedToday.id, watchingToday.id]
        model.catalogDays[tomorrowWeekday] = [plannedTomorrow.id]

        model.accountCollectionTypes = [
            plannedToday.id: 1,
            watchingToday.id: 3,
            plannedTomorrow.id: 1,
        ]
        model.accountCollectionIDs = Set(model.accountCollectionTypes.keys)

        let personal = model.discoverSchedule
        #expect(personal.isPersonal)
        #expect(personal.title == "追更时刻表")
        #expect(personal.items.map(\.subject.id) == [watchingToday.id])
        #expect(personal.items.allSatisfy { $0.isFollowed })

        // Moving the only watching show to 想看 falls back to the public schedule.
        model.accountCollectionTypes[watchingToday.id] = 1

        let fallback = model.discoverSchedule
        #expect(!fallback.isPersonal)
        #expect(fallback.title == "今日放送时刻")
        #expect(!fallback.items.isEmpty)
        #expect(fallback.items.allSatisfy { !$0.isFollowed })
    }

    @Test func discoverScheduleConvertsAppleWeekdayForBgmlistAirings() throws {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }

        let cal = DiscoveryPolicy.calendar
        let now = Date.now
        let todayAppleWeekday = cal.component(.weekday, from: now)
        let todayStart = cal.startOfDay(for: now)

        // Same-day airing at 23:30 Asia/Shanghai and post-midnight next-day airing at 01:00 Asia/Shanghai.
        let sameDayAnchor = try #require(cal.date(byAdding: .minute, value: 23 * 60 + 30, to: todayStart))
        let postMidnightAnchor = try #require(cal.date(byAdding: .minute, value: 25 * 60, to: todayStart))

        let sameDayShow = makeSubject(id: 401, title: "当晚新番", weekday: todayAppleWeekday, broadcastTime: "时间未公布")
        let midnightShow = makeSubject(id: 402, title: "跨午夜新番", weekday: todayAppleWeekday, broadcastTime: "时间未公布")
        let untimedShow = makeSubject(id: 403, title: "长篇年番", weekday: todayAppleWeekday, broadcastTime: "时间未公布")

        for subject in [sameDayShow, midnightShow, untimedShow] {
            model.catalogSubjects[subject.id] = subject
        }
        model.catalogDays[todayAppleWeekday] = [sameDayShow.id, midnightShow.id, untimedShow.id]
        model.calendarAirings = [
            401: BgmlistAiring(anchor: sameDayAnchor, timeZone: DiscoveryPolicy.calendar.timeZone),
            402: BgmlistAiring(anchor: postMidnightAnchor, timeZone: DiscoveryPolicy.calendar.timeZone),
        ]

        let schedule = model.discoverSchedule
        #expect(!schedule.isPersonal)

        let sameDayItem = try #require(schedule.items.first { $0.subject.id == sameDayShow.id })
        // Must resolve exact "23:30" (not "周X 23:30" misparsed as untimed).
        #expect(sameDayItem.timeLabel == "23:30")
        #expect(sameDayItem.hasDistinctTimeBadge)

        let midnightItem = try #require(schedule.items.first { $0.subject.id == midnightShow.id })
        // Post-midnight slot keeps weekday prefix and stays upcoming (sortMinutes = 1500 > nowMinutes).
        #expect(midnightItem.timeLabel.hasSuffix("01:00"))
        #expect(midnightItem.hasDistinctTimeBadge)
        #expect(midnightItem.statusLabel == "下一部将播" || midnightItem.statusLabel == "今晚待播")

        let untimedItem = try #require(schedule.items.first { $0.subject.id == untimedShow.id })
        #expect(untimedItem.timeLabel.isEmpty)
        #expect(!untimedItem.hasDistinctTimeBadge)
        #expect(untimedItem.statusLabel == "今日更新")
        #expect(!untimedItem.isNext)
    }

    @Test func fixtureCalendarIsFollowedOnlyMatchesWatchingState() {
        let (suite, defaults, model) = makeModel(fixtures: true)
        defer { defaults.removePersistentDomain(forName: suite) }

        let watching = model.library.subjects.first { $0.followState == .watching }
        let planned = model.library.subjects.first { $0.followState == .planned }
        #expect(watching != nil)
        #expect(planned != nil)
        if let watching {
            #expect(model.calendarIsFollowed(watching))
        }
        if let planned {
            #expect(!model.calendarIsFollowed(planned))
        }
    }
}
