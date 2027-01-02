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

    private func makeSubject(
        id: Int,
        title: String,
        weekday: Int,
        broadcastTime: String = "20:00",
        totalEpisodes: Int = 12,
        declaredTotalEpisodes: Int? = 12,
        rating: Double? = 7.5
    ) -> Subject {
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
            rating: rating,
            totalEpisodes: totalEpisodes,
            weekday: weekday,
            broadcastTime: broadcastTime,
            followState: .planned,
            updateState: .scheduled,
            isSeasonPick: false,
            declaredTotalEpisodes: declaredTotalEpisodes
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

        // Same-day airing at 23:30, early-morning today at 01:00 (from Bangumi yesterday),
        // and tomorrow's post-midnight 01:00 (from Bangumi today -> re-bucketed to tomorrow under natural-day 00:00 rule).
        let yesterdayAppleWeekday = ((todayAppleWeekday + 5) % 7) + 1
        let sameDayAnchor = try #require(cal.date(byAdding: .minute, value: 23 * 60 + 30, to: todayStart))
        let earlyTodayAnchor = try #require(cal.date(byAdding: .minute, value: 1 * 60, to: todayStart))
        let tomorrowAnchor = try #require(cal.date(byAdding: .minute, value: 25 * 60, to: todayStart))

        let sameDayShow = makeSubject(id: 401, title: "当晚新番", weekday: todayAppleWeekday, broadcastTime: "时间未公布")
        let earlyTodayShow = makeSubject(id: 402, title: "今日凌晨新番", weekday: yesterdayAppleWeekday, broadcastTime: "时间未公布")
        let tomorrowShow = makeSubject(id: 404, title: "明日凌晨新番", weekday: todayAppleWeekday, broadcastTime: "时间未公布")
        let untimedShow = makeSubject(id: 403, title: "长篇年番", weekday: todayAppleWeekday, broadcastTime: "时间未公布")

        for subject in [sameDayShow, earlyTodayShow, tomorrowShow, untimedShow] {
            model.catalogSubjects[subject.id] = subject
        }
        model.catalogDays[todayAppleWeekday] = [sameDayShow.id, tomorrowShow.id, untimedShow.id]
        model.catalogDays[yesterdayAppleWeekday] = [earlyTodayShow.id]
        model.calendarAirings = [
            401: BgmlistAiring(anchor: sameDayAnchor, timeZone: DiscoveryPolicy.calendar.timeZone),
            402: BgmlistAiring(anchor: earlyTodayAnchor, timeZone: DiscoveryPolicy.calendar.timeZone),
            404: BgmlistAiring(anchor: tomorrowAnchor, timeZone: DiscoveryPolicy.calendar.timeZone),
        ]

        let schedule = model.discoverSchedule
        #expect(!schedule.isPersonal)

        let sameDayItem = try #require(schedule.items.first { $0.subject.id == sameDayShow.id })
        // Must resolve exact "23:30" (not "周X 23:30" misparsed as untimed).
        #expect(sameDayItem.timeLabel == "23:30")
        #expect(sameDayItem.hasDistinctTimeBadge)

        let earlyTodayItem = try #require(schedule.items.first { $0.subject.id == earlyTodayShow.id })
        // Early-morning Beijing slot re-buckets from yesterday onto today with pure "01:00" clock.
        #expect(earlyTodayItem.timeLabel == "01:00")
        #expect(earlyTodayItem.hasDistinctTimeBadge)

        // Tomorrow's 01:00 show moves off today onto tomorrow under natural-day 00:00 bucketing.
        #expect(schedule.items.first { $0.subject.id == tomorrowShow.id } == nil)
        let tomorrow = try #require(cal.date(byAdding: .day, value: 1, to: todayStart))
        #expect(model.calendarSubjects(on: tomorrow, calendar: cal).contains { $0.id == tomorrowShow.id })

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

    @Test func finishedShowIsFilteredFromCalendarTodayScheduleLibraryAndAiringClock() throws {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer {
            model.contentStore.clear()
            model.catalogDB.clear()
            defaults.removePersistentDomain(forName: suite)
        }

        let cal = DiscoveryPolicy.calendar
        let now = Date.now
        let todayWeekday = cal.component(.weekday, from: now)
        let finaleDay = try #require(cal.date(byAdding: .day, value: -7, to: now))
        let formatter = DateFormatter()
        formatter.calendar = cal
        formatter.timeZone = cal.timeZone
        formatter.dateFormat = "yyyy-MM-dd"

        let finished = makeSubject(id: 624_923, title: "已完结魔女", weekday: todayWeekday, broadcastTime: "时间未公布")
        let ongoing = makeSubject(id: 634_587, title: "仍在播哥布林", weekday: todayWeekday, broadcastTime: "时间未公布")

        model.catalogSubjects[finished.id] = finished
        model.catalogSubjects[ongoing.id] = ongoing
        model.catalogDays[todayWeekday] = [finished.id, ongoing.id]
        model.accountCollectionTypes = [finished.id: 3, ongoing.id: 3]
        model.accountCollectionIDs = [finished.id, ongoing.id]

        let finishedAnchor = try #require(cal.date(bySettingHour: 20, minute: 30, second: 0, of: now))
        let ongoingAnchor = try #require(cal.date(bySettingHour: 21, minute: 0, second: 0, of: now))
        model.calendarAirings = [
            finished.bgmSubjectId: BgmlistAiring(anchor: finishedAnchor, timeZone: cal.timeZone),
            ongoing.bgmSubjectId: BgmlistAiring(anchor: ongoingAnchor, timeZone: cal.timeZone),
        ]

        // 12 episodes ending last week (`finaleDay`).
        let finishedEpisodes: [Episode] = (0..<12).map { index in
            let epDate = cal.date(byAdding: .day, value: -(11 - index) * 7, to: finaleDay)!
            return CatalogEpisode(
                id: 90_000 + index,
                sort: Double(index + 1),
                ep: Double(index + 1),
                name: "Ep \(index + 1)",
                airdate: formatter.string(from: epDate)
            ).episode(subjectID: finished.id)
        }
        // Ongoing show has episode 12 airing today.
        let ongoingEpisodes: [Episode] = (0..<12).map { index in
            let epDate = cal.date(byAdding: .day, value: -(11 - index) * 7, to: now)!
            return CatalogEpisode(
                id: 91_000 + index,
                sort: Double(index + 1),
                ep: Double(index + 1),
                name: "Ep \(index + 1)",
                airdate: formatter.string(from: epDate)
            ).episode(subjectID: ongoing.id)
        }
        model.catalogEpisodes[finished.id] = finishedEpisodes
        model.catalogEpisodes[ongoing.id] = ongoingEpisodes

        // Today excludes the finished show across every calendar/schedule/library surface.
        #expect(model.calendarSubjects(on: now, calendar: cal).map(\.id) == [ongoing.id])
        #expect(model.todayFollowedSubjectIDs == [ongoing.id])
        #expect(model.libraryCounts[.today] == 1)
        #expect(model.discoverSchedule.isPersonal)
        #expect(model.discoverSchedule.items.map(\.subject.id) == [ongoing.id])
        #expect(model.makeDiscoveryTodayShelf()?.picks.map(\.subjectID) == [ongoing.id])
        #expect(model.activeCalendarAiring(for: finished, on: now, calendar: cal) == nil)
        #expect(model.calendarAiringDisplay(for: finished, on: now, calendar: cal) == nil)
        #expect(model.activeCalendarAiring(for: ongoing, on: now, calendar: cal) != nil)

        // Switching back to the finale day itself keeps the finished show visible.
        let finaleDayIDs = Set(model.calendarSubjects(on: finaleDay, calendar: cal).map(\.id))
        #expect(finaleDayIDs.contains(finished.id))
        #expect(model.activeCalendarAiring(for: finished, on: finaleDay, calendar: cal) != nil)
    }

    @Test func verifyFollowedCalendarCompletionFetchesSparseCalendarMetadataAndFiltersFinishedShow() async throws {
        let cal = DiscoveryPolicy.calendar
        let now = Date.now
        let todayWeekday = cal.component(.weekday, from: now)
        let finaleDay = try #require(cal.date(byAdding: .day, value: -7, to: now))
        let formatter = DateFormatter()
        formatter.calendar = cal
        formatter.timeZone = cal.timeZone
        formatter.dateFormat = "yyyy-MM-dd"

        let episodesJSON: [[String: Any]] = (0..<12).map { index in
            let epDate = cal.date(byAdding: .day, value: -(11 - index) * 7, to: finaleDay)!
            return [
                "id": 80_000 + index,
                "sort": index + 1,
                "ep": index + 1,
                "name": "Episode \(index + 1)",
                "airdate": formatter.string(from: epDate),
                "duration": "00:23:40",
            ]
        }
        let subjectPayload = try JSONSerialization.data(withJSONObject: [
            "id": 624_923,
            "type": 2,
            "name": "どうも、好きな人に惚れ薬を依頼された魔女です。",
            "name_cn": "你好，我是受心上人所托来做恋爱药的魔女。",
            "date": formatter.string(from: cal.date(byAdding: .day, value: -77, to: finaleDay)!),
            "eps": 12,
            "total_episodes": 12,
            "platform": "TV",
        ])
        let episodesPayload = try JSONSerialization.data(withJSONObject: [
            "total": 12,
            "data": episodesJSON,
        ])

        final class MockCalendarVerifyTransport: BangumiTransport, @unchecked Sendable {
            let subjectData: Data
            let episodesData: Data
            init(subjectData: Data, episodesData: Data) {
                self.subjectData = subjectData
                self.episodesData = episodesData
            }
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                if path.contains("/v0/subjects/624923") {
                    return BangumiHTTPResult(data: subjectData, statusCode: 200, headers: [:])
                }
                if path.contains("/v0/episodes") {
                    return BangumiHTTPResult(data: episodesData, statusCode: 200, headers: [:])
                }
                return BangumiHTTPResult(data: Data("{}".utf8), statusCode: 404, headers: [:])
            }
        }
        struct Factory: BangumiTransportFactory {
            let transport: any BangumiTransport
            func makeTransport() -> any BangumiTransport { transport }
        }

        let suiteName = "com.doki.appcore.verify.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let transport = MockCalendarVerifyTransport(subjectData: subjectPayload, episodesData: episodesPayload)
        let model = AppModel(
            defaults: defaults,
            environment: PlatformEnvironment.testing(
                credentials: InMemoryCredentialStore(),
                transportFactory: Factory(transport: transport)
            )
        )
        defer {
            model.contentStore.clear()
            model.catalogDB.clear()
            defaults.removePersistentDomain(forName: suiteName)
        }
        model.usesFixtures = false
        model.catalogSubjects = [:]
        model.catalogDays = [:]

        // Sparse /calendar subject: totalEpisodes is 0 and no local episodes yet.
        let sparse = Subject(
            id: "bgm-624923",
            bgmSubjectId: 624_923,
            title: "你好，我是受心上人所托来做恋爱药的魔女。",
            originalTitle: "どうも、好きな人に惚れ薬を依頼された魔女です。",
            tagline: "",
            synopsis: "",
            year: 2026,
            season: "TV",
            genres: [],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "8BB8C8",
            rating: 6.9,
            totalEpisodes: 0,
            weekday: todayWeekday,
            broadcastTime: "时间未公布",
            followState: .watching,
            updateState: .scheduled,
            isSeasonPick: true
        )
        model.catalogSubjects[sparse.id] = sparse
        model.catalogDays[todayWeekday] = [sparse.id]
        model.accountCollectionTypes = [sparse.id: 3]
        model.accountCollectionIDs = [sparse.id]

        // Before verification: conservative rule keeps sparse entry visible.
        #expect(model.calendarSubjects(on: now, calendar: cal).map(\.id) == [sparse.id])

        await model.verifyFollowedCalendarCompletion(on: now, calendar: cal)

        // After verification: totalEpisodes & episodes populated, finished show removed.
        #expect(model.catalogSubjects[sparse.id]?.totalEpisodes == 12)
        #expect(model.catalogSubjects[sparse.id]?.declaredTotalEpisodes == 12)
        #expect(model.catalogEpisodes[sparse.id]?.count == 12)
        #expect(model.calendarSubjects(on: now, calendar: cal).isEmpty)
        #expect(model.discoverSchedule.items.isEmpty)
        #expect(model.episodeLoadFailures[sparse.id] == nil)
    }

    @Test func verifyCalendarCompletionKeepsShowWhenBangumiDeclaresEpsZero() async throws {
        let cal = DiscoveryPolicy.calendar
        let now = Date.now
        let todayWeekday = cal.component(.weekday, from: now)
        let firstEpDay = try #require(cal.date(byAdding: .day, value: -84, to: now))
        let formatter = DateFormatter()
        formatter.calendar = cal
        formatter.timeZone = cal.timeZone
        formatter.dateFormat = "yyyy-MM-dd"

        let subjectPayload = try JSONSerialization.data(withJSONObject: [
            "id": 390_200,
            "type": 2,
            "name": "列女战纪：女娲石记",
            "name_cn": "列女战纪：女娲石记",
            "date": formatter.string(from: firstEpDay),
            "eps": 0,
            "total_episodes": 1,
            "platform": "WEB",
        ])
        let episodesPayload = try JSONSerialization.data(withJSONObject: [
            "total": 1,
            "data": [[
                "id": 99_001,
                "sort": 1,
                "ep": 1,
                "name": "第一回",
                "airdate": formatter.string(from: firstEpDay),
                "duration": "00:20:00",
            ]],
        ])

        final class MockEpsZeroTransport: BangumiTransport, @unchecked Sendable {
            let subjectData: Data
            let episodesData: Data
            init(subjectData: Data, episodesData: Data) {
                self.subjectData = subjectData
                self.episodesData = episodesData
            }
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                if path.contains("/v0/subjects/390200") {
                    return BangumiHTTPResult(data: subjectData, statusCode: 200, headers: [:])
                }
                if path.contains("/v0/episodes") {
                    return BangumiHTTPResult(data: episodesData, statusCode: 200, headers: [:])
                }
                return BangumiHTTPResult(data: Data("{}".utf8), statusCode: 404, headers: [:])
            }
        }
        struct Factory: BangumiTransportFactory {
            let transport: any BangumiTransport
            func makeTransport() -> any BangumiTransport { transport }
        }

        let suiteName = "com.doki.appcore.verify.epszero.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let model = AppModel(
            defaults: defaults,
            environment: PlatformEnvironment.testing(
                credentials: InMemoryCredentialStore(),
                transportFactory: Factory(transport: MockEpsZeroTransport(subjectData: subjectPayload, episodesData: episodesPayload))
            )
        )
        defer {
            model.contentStore.clear()
            model.catalogDB.clear()
            defaults.removePersistentDomain(forName: suiteName)
        }
        model.usesFixtures = false
        model.catalogSubjects = [:]
        model.catalogDays = [:]

        let ongoingUnknown = makeSubject(
            id: 390_200,
            title: "列女战纪：女娲石记",
            weekday: todayWeekday,
            broadcastTime: "时间未公布",
            totalEpisodes: 0,
            declaredTotalEpisodes: nil
        )
        model.catalogSubjects[ongoingUnknown.id] = ongoingUnknown
        model.catalogDays[todayWeekday] = [ongoingUnknown.id]

        await model.verifyCalendarDayCompletion(on: now, calendar: cal)

        #expect(model.catalogSubjects[ongoingUnknown.id]?.totalEpisodes == 1)
        #expect(model.catalogSubjects[ongoingUnknown.id]?.declaredTotalEpisodes == 0)
        #expect(model.calendarSubjects(on: now, calendar: cal).map(\.id) == [ongoingUnknown.id])
    }

    @Test func coldStartRestoresCachedBgmlistClocksAndEndDates() throws {
        let suiteName = "com.doki.appcore.bgmlist.restore.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let env = PlatformEnvironment.testing(credentials: InMemoryCredentialStore())

        let cal = DiscoveryPolicy.calendar
        let now = Date.now
        let todayWeekday = cal.component(.weekday, from: now)
        let activeAnchor = try #require(cal.date(bySettingHour: 21, minute: 30, second: 0, of: now))
        let endedDate = try #require(cal.date(byAdding: .day, value: -7, to: activeAnchor))

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        struct DiskCache: Encodable {
            let fetchedAt: Date
            let schedule: BgmlistSchedule
        }

        let seedModel = AppModel(defaults: defaults, environment: env)
        defer {
            seedModel.contentStore.clear()
            seedModel.catalogDB.clear()
            defaults.removePersistentDomain(forName: suiteName)
        }
        let schedule = BgmlistSchedule(items: [
            .init(
                title: "Active Show",
                begin: iso.string(from: activeAnchor),
                broadcast: "R/\(iso.string(from: activeAnchor))/P7D",
                end: "",
                sites: [.init(site: "bangumi", id: "500101")]
            ),
            .init(
                title: "Ended Show",
                begin: iso.string(from: endedDate),
                broadcast: "R/\(iso.string(from: endedDate))/P7D",
                end: iso.string(from: endedDate),
                sites: [.init(site: "bangumi", id: "500102")]
            ),
        ])
        seedModel.contentStore.write(DiskCache(fetchedAt: now, schedule: schedule), key: "bgmlist-onair-v1")

        // New AppModel instance simulates cold launch before opening the Calendar tab.
        let relaunched = AppModel(defaults: defaults, environment: env)
        relaunched.usesFixtures = false
        let activeSubject = makeSubject(id: 500_101, title: "连载中作品", weekday: todayWeekday, broadcastTime: "时间未公布")
        let endedSubject = makeSubject(id: 500_102, title: "bgmlist已完结作品", weekday: todayWeekday, broadcastTime: "时间未公布")
        relaunched.catalogSubjects = [activeSubject.id: activeSubject, endedSubject.id: endedSubject]
        relaunched.catalogDays = [todayWeekday: [activeSubject.id, endedSubject.id]]

        #expect(relaunched.calendarAirings[500_101] != nil)
        #expect(relaunched.calendarBgmlistEndDates[500_102] != nil)
        #expect(relaunched.calendarSubjects(on: now, calendar: cal).map(\.id) == [activeSubject.id])
        let scheduleItem = try #require(relaunched.discoverSchedule.items.first { $0.subject.id == activeSubject.id })
        #expect(scheduleItem.timeLabel == "21:30")
    }

    @Test func broadcastChronicleHeroSelectionAndTimelineBuilder() throws {
        let cal = DiscoveryPolicy.calendar
        let baseDay = cal.startOfDay(for: Date.now)
        let now = try #require(cal.date(bySettingHour: 20, minute: 0, second: 0, of: baseDay))

        let airedShow = makeSubject(id: 701_001, title: "早间已播番", weekday: 1, broadcastTime: "10:00", rating: 8.6)
        let followedSoon = makeSubject(id: 701_002, title: "在追即将开播", weekday: 1, broadcastTime: "20:30", rating: 7.4)
        let sameSlotSecond = makeSubject(id: 701_003, title: "同槽第二部高分", weekday: 1, broadcastTime: "20:30", rating: 8.9)
        let followedAired = makeSubject(id: 701_004, title: "在追今日已播", weekday: 1, broadcastTime: "12:00", rating: 8.1)
        let untimedShow = makeSubject(id: 701_005, title: "时刻待定番", weekday: 1, broadcastTime: "时间未公布", rating: 7.9)
        let extraUntimed = makeSubject(id: 701_006, title: "时刻待定二号", weekday: 1, broadcastTime: "时间未公布", rating: 6.8)

        let entries: [CalendarDayEntry] = [
            CalendarDayEntry(subject: airedShow, airingDisplay: CalendarAiringDisplay(shortLabel: "已播 10:00", label: "已播 10:00", sortMinutes: 10 * 60), isFollowed: false),
            CalendarDayEntry(subject: followedAired, airingDisplay: CalendarAiringDisplay(shortLabel: "已播 12:00", label: "已播 12:00", sortMinutes: 12 * 60), isFollowed: true),
            CalendarDayEntry(subject: followedSoon, airingDisplay: CalendarAiringDisplay(shortLabel: "稍后 20:30", label: "稍后 20:30", sortMinutes: 20 * 60 + 30), isFollowed: true),
            CalendarDayEntry(subject: sameSlotSecond, airingDisplay: CalendarAiringDisplay(shortLabel: "稍后 20:30", label: "稍后 20:30", sortMinutes: 20 * 60 + 30), isFollowed: false),
            CalendarDayEntry(subject: untimedShow, airingDisplay: nil, isFollowed: false),
            CalendarDayEntry(subject: extraUntimed, airingDisplay: nil, isFollowed: false),
        ]

        // 1. Hero lineup prioritizes followed upcoming -> followed aired -> timed high-score -> untimed, capped at 5
        let lineup = BroadcastChronicleBuilder.heroLineup(
            today: baseDay,
            todayEntries: entries,
            now: now,
            limit: 5,
            preferWidescreen: true,
            hasPreferredArtwork: { $0.id == sameSlotSecond.id },
            hasSynopsis: { _ in true },
            calendar: cal
        )
        #expect(lineup.isToday == true)
        #expect(lineup.items.count == 5)
        #expect(lineup.items[0].subject.id == followedSoon.id)
        #expect(lineup.items[1].subject.id == followedAired.id)
        #expect(lineup.items[2].subject.id == sameSlotSecond.id)
        #expect(lineup.items[3].subject.id == airedShow.id)
        #expect(lineup.items[4].subject.id == untimedShow.id)

        // 2. Fallback to nearest future day when today is empty
        let tomorrow = try #require(cal.date(byAdding: .day, value: 1, to: baseDay))
        let fallbackLineup = BroadcastChronicleBuilder.heroLineup(
            today: baseDay,
            todayEntries: [],
            fallbackCandidates: [(tomorrow, "明天", [entries[2]])],
            now: now,
            limit: 5,
            preferWidescreen: false,
            hasPreferredArtwork: { _ in true },
            hasSynopsis: { _ in true },
            calendar: cal
        )
        #expect(fallbackLineup.isToday == false)
        #expect(fallbackLineup.relativeDayLabel == "明天")
        #expect(fallbackLineup.items.map(\.subject.id) == [followedSoon.id])

        // 3. Chronicle snapshot deduplicates identical clock labels and inserts NOW divider cleanly
        let snapshot = BroadcastChronicleBuilder.snapshot(
            entries: entries,
            filter: .all,
            isSelectedToday: true,
            now: now,
            calendar: cal
        )
        #expect(snapshot.allCount == 6)
        #expect(snapshot.followedCount == 2)
        #expect(snapshot.upcomingCount == 4)
        #expect(snapshot.hasNowMarker == true)
        #expect(snapshot.rows.count == 7)
        if case .nowMarker(let clock) = snapshot.rows[2] {
            #expect(clock == "20:00")
        } else {
            Issue.record("Expected NOW marker between 12:00 aired and 20:30 upcoming")
        }

        let chronicleEntries: [BroadcastChronicleEntry] = snapshot.rows.compactMap {
            if case .entry(let entry) = $0 { return entry }
            return nil
        }
        #expect(chronicleEntries[2].showClockLabel == true)  // first 20:30
        #expect(chronicleEntries[3].showClockLabel == false) // second 20:30 deduplicated
        #expect(chronicleEntries[4].showClockLabel == true)  // first untimed ("待定")
        #expect(chronicleEntries[5].showClockLabel == false) // second untimed deduplicated
        #expect(snapshot.daypartGroups.map(\.daypart) == [.afternoon, .primeTime, .unknown])

        // 4. Airing-now tag uses "放送中" (not "直播中") and cross-day weekday prefixes split cleanly from HH:mm
        let airingNowShow = makeSubject(id: 701_007, title: "正在放送番", weekday: 1, broadcastTime: "19:50", rating: 8.2)
        let crossDayShow = makeSubject(id: 701_008, title: "跨天星期番", weekday: 7, broadcastTime: "17:00", rating: 7.3)
        let airingNowEntry = CalendarDayEntry(
            subject: airingNowShow,
            airingDisplay: CalendarAiringDisplay(shortLabel: "已播 19:50", label: "已播 19:50", sortMinutes: 19 * 60 + 50),
            isFollowed: false
        )
        let crossDayEntry = CalendarDayEntry(
            subject: crossDayShow,
            airingDisplay: CalendarAiringDisplay(shortLabel: "周日 17:00", label: "周日 17:00 播出", sortMinutes: 17 * 60),
            isFollowed: false
        )
        let liveSnap = BroadcastChronicleBuilder.snapshot(
            entries: [airingNowEntry],
            filter: .all,
            isSelectedToday: true,
            now: now,
            calendar: cal
        )
        if case .entry(let e) = liveSnap.rows.first {
            #expect(e.clockText == "19:50")
            #expect(e.statusTag == "放送中")
        } else {
            Issue.record("Expected airing-now chronicle entry")
        }

        let nonTodaySnap = BroadcastChronicleBuilder.snapshot(
            entries: [crossDayEntry],
            filter: .all,
            isSelectedToday: false,
            now: now,
            calendar: cal
        )
        if case .entry(let e) = nonTodaySnap.rows.first {
            #expect(e.clockText == "17:00")
            #expect(e.statusTag == "周日")
        } else {
            Issue.record("Expected cross-day chronicle entry")
        }
    }

    @Test func naturalDayRebucketingPremiereFilteringAniListHiatusAndUpcomingPremieres() throws {
        var bj = Calendar(identifier: .gregorian)
        bj.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let iso = ISO8601DateFormatter()

        // Reference: Saturday 2027-01-02 12:00 Beijing
        let satJan2 = try #require(iso.date(from: "2027-01-02T04:00:00Z"))
        let friJan1 = try #require(iso.date(from: "2027-01-01T04:00:00Z"))
        let sunJan3 = try #require(iso.date(from: "2027-01-03T04:00:00Z"))
        let satJan9 = try #require(iso.date(from: "2027-01-09T04:00:00Z"))
        let sunJan10 = try #require(iso.date(from: "2027-01-10T04:00:00Z"))

        let suite = "com.doki.tests.schedule-accuracy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = false

        // 1. Stale Bangumi Friday show whose bgmlist clock is actually Sunday 17:00 (already premiered Dec 27)
        let spiritCircle = makeSubject(id: 718_694, title: "魂环", weekday: 6, broadcastTime: "时间未公布", rating: 7.3) // Apple weekday 6 = Fri
        // 2. Midnight show (Bangumi Friday -> Beijing Saturday 00:00, premiering Sat Jan 2)
        let midnightShow = makeSubject(id: 478_555, title: "末世孤雄", weekday: 6, broadcastTime: "时间未公布", rating: 6.1)
        // 3. Not-yet-premiered seasonal show (Bangumi Saturday -> premieres Sat Jan 9 23:30)
        let futureShow = makeSubject(id: 662_388, title: "落语朱音 第二季", weekday: 7, broadcastTime: "时间未公布", rating: 8.0)
        // 4. AniList-tracked show on hiatus Jan 3 (airs ep 5 on Jan 10 21:00 Beijing)
        let hiatusShow = Subject(
            id: "bgm-700099",
            bgmSubjectId: 700_099,
            title: "停播测试番",
            originalTitle: "ハイエイタスアニメ",
            tagline: "",
            synopsis: "",
            year: 2027,
            season: "2027 冬",
            genres: [],
            posterAsset: "p",
            backdropAsset: "b",
            accentHex: "#ffffff",
            rating: 8.4,
            totalEpisodes: 12,
            weekday: 7,
            broadcastTime: "时间未公布",
            followState: .planned,
            updateState: .scheduled,
            isSeasonPick: false
        )

        model.catalogSubjects = [
            spiritCircle.id: spiritCircle,
            midnightShow.id: midnightShow,
            futureShow.id: futureShow,
            hiatusShow.id: hiatusShow,
        ]
        // Bangumi's raw /calendar days (Apple weekday: 1=Sun, 6=Fri, 7=Sat)
        model.catalogDays = [
            6: [spiritCircle.id, midnightShow.id],
            7: [futureShow.id],
            1: [hiatusShow.id],
        ]

        let dec27Sun1700 = try #require(iso.date(from: "2026-12-27T09:00:00Z")) // Sun 17:00 BJ
        let jan2Sat0000 = try #require(iso.date(from: "2027-01-01T16:00:00Z"))  // Sat 00:00 BJ
        let jan9Sat2330 = try #require(iso.date(from: "2027-01-09T15:30:00Z"))  // Sat 23:30 BJ
        let jan10Sun2100 = try #require(iso.date(from: "2027-01-10T13:00:00Z")) // Sun 21:00 BJ

        model.calendarAirings = [
            718_694: BgmlistAiring(anchor: dec27Sun1700, begin: dec27Sun1700),
            478_555: BgmlistAiring(anchor: jan2Sat0000, begin: jan2Sat0000),
            662_388: BgmlistAiring(anchor: jan9Sat2330, begin: jan9Sat2330),
        ]
        model.calendarBgmlistBeginDates = [
            718_694: dec27Sun1700,
            478_555: jan2Sat0000,
            662_388: jan9Sat2330,
        ]
        model.calendarAniListSnapshot = AniListScheduleSnapshot(
            windowStart: try #require(iso.date(from: "2027-01-01T00:00:00Z")),
            windowEnd: try #require(iso.date(from: "2027-01-15T00:00:00Z")),
            episodes: [
                AniListAiringEpisode(
                    mediaID: 99001,
                    episode: 5,
                    airingAt: jan10Sun2100,
                    titleNative: "ハイエイタスアニメ"
                ),
                // Simulate AniList early pre-airing conflict for futureShow (Jan 2 20:30 vs bgmlist Jan 9 23:30):
                // bgmlist must win so Broadcast matches Detail's official JP TV schedule!
                AniListAiringEpisode(
                    mediaID: 99002,
                    episode: 1,
                    airingAt: try #require(iso.date(from: "2027-01-02T12:30:00Z")),
                    titleNative: "落语朱音 第二季"
                ),
            ]
        )

        // Friday Jan 1: neither Spirit Circle (Sun) nor Midnight Show (Sat) belongs here!
        #expect(model.calendarSubjects(on: friJan1, calendar: bj).isEmpty)

        // Saturday Jan 2: Midnight Show airs at 00:00 (premiere ep 1); Future Show (Jan 9) is strictly excluded!
        let satEntries = model.calendarSortedDayEntries(on: satJan2, calendar: bj)
        #expect(satEntries.map(\.subject.id) == [midnightShow.id])
        #expect(satEntries[0].airingDisplay?.shortLabel.hasSuffix("00:00") == true)
        #expect(satEntries[0].isPremiere == true)
        #expect(satEntries[0].episodeNumber == 1)

        // Sunday Jan 3: Spirit Circle re-bucketed from stale Friday -> Sunday 17:00; Hiatus Show skipped!
        let sunEntries = model.calendarSortedDayEntries(on: sunJan3, calendar: bj)
        #expect(sunEntries.map(\.subject.id) == [spiritCircle.id])
        #expect(sunEntries[0].airingDisplay?.shortLabel == "17:00")

        // Saturday Jan 9: Future Show premieres with exact clock & premiere flag!
        let jan9Entries = model.calendarSortedDayEntries(on: satJan9, calendar: bj)
        #expect(jan9Entries.map(\.subject.id) == [midnightShow.id, futureShow.id])
        let futureEntry = try #require(jan9Entries.first { $0.subject.id == futureShow.id })
        #expect(futureEntry.airingDisplay?.shortLabel == "23:30")
        #expect(futureEntry.isPremiere == true)
        #expect(futureEntry.episodeNumber == 1)

        // Sunday Jan 10: Hiatus Show returns with exact AniList episode 5 at 21:00!
        let jan10Entries = model.calendarSortedDayEntries(on: sunJan10, calendar: bj)
        let returnedEntry = try #require(jan10Entries.first { $0.subject.id == hiatusShow.id })
        #expect(returnedEntry.airingDisplay?.shortLabel == "21:00")
        #expect(returnedEntry.episodeNumber == 5)
        #expect(returnedEntry.isPremiere == false)

        // Upcoming Premieres after Sat Jan 2 lists Future Show with exact date & clock!
        let upcoming = model.calendarUpcomingPremieres(after: satJan2, referenceToday: satJan2)
        #expect(upcoming.map(\.subject.id) == [futureShow.id])
        #expect(upcoming[0].clockText == "23:30")
        #expect(upcoming[0].daysUntil == 7)
        #expect(upcoming[0].scheduleBadgeText == "1月9日 周六 23:30 首播")
    }

    @Test("Detail upcoming watchAction aligns Japan 25:05 midnight rollover to Beijing next-day bgmlist date and relative upcoming labels stay anchored to real today")
    func detailUpcomingWatchActionAlignsMidnightRolloverWithBroadcast() throws {
        var bj = Calendar(identifier: .gregorian)
        bj.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let satJan3 = try #require(DateComponents(calendar: bj, timeZone: bj.timeZone, year: 2099, month: 1, day: 3, hour: 12).date)
        let sunJan4 = try #require(DateComponents(calendar: bj, timeZone: bj.timeZone, year: 2099, month: 1, day: 4, hour: 12).date)
        let monJan5At0005 = try #require(DateComponents(calendar: bj, timeZone: bj.timeZone, year: 2099, month: 1, day: 5, hour: 0, minute: 5).date)
        let monJan12At0005 = try #require(DateComponents(calendar: bj, timeZone: bj.timeZone, year: 2099, month: 1, day: 12, hour: 0, minute: 5).date)

        let suite = "com.doki.tests.detail-rollover.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = false

        // Show airs Sunday 25:05 JST = Monday Jan 5 00:05 Beijing.
        // Bangumi records Japan's 30-hour broadcast dates (2099-01-04 / 2099-01-11).
        let swordMaster = Subject(
            id: "bgm-5001", bgmSubjectId: 5001, title: "和我同居的剑圣女师父实在太可爱", originalTitle: "Sword Master",
            tagline: "", synopsis: "", year: 2099, season: "2099冬", genres: [],
            posterAsset: nil, backdropAsset: nil, accentHex: "#3C5E8C", rating: 7.0,
            totalEpisodes: 12, weekday: 7, broadcastTime: "",
            followState: .planned, updateState: .scheduled, isSeasonPick: false,
            airDate: "2099-01-04"
        )
        let ep1 = CatalogEpisode(id: 50011, sort: 1, airdate: "2099-01-04").episode(subjectID: swordMaster.id)
        let ep2 = CatalogEpisode(id: 50012, sort: 2, airdate: "2099-01-11").episode(subjectID: swordMaster.id)

        model.catalogSubjects[swordMaster.id] = swordMaster
        model.catalogDays[1] = [swordMaster.id]
        model.catalogEpisodes[swordMaster.id] = [ep1, ep2]
        model.calendarAirings[5001] = BgmlistAiring(anchor: monJan5At0005, begin: monJan5At0005)
        model.calendarBgmlistBeginDates[5001] = monJan5At0005

        // 1. Episode 1 & Episode 2 effective air dates shift cleanly to Monday 00:05 Beijing.
        #expect(model.effectiveEpisodeAirDate(ep1, for: swordMaster) == monJan5At0005)
        #expect(model.effectiveEpisodeAirDate(ep2, for: swordMaster) == monJan12At0005)

        // 2. Detail primary watchAction formats Beijing Monday Jan 5 (matching Detail's "周一 00:05 更新" and Broadcast's "1月5日 00:05 首播").
        let action = model.subjectWatchAction(for: swordMaster)
        #expect(action == .upcoming(monJan5At0005))
        #expect(action.title == "预计 1月5日 放送")

        // 3. Viewing Tomorrow (Jan 4) when real today is Sat Jan 3 must label Jan 5 as "后天 · 1月5日" (2天后), NOT "明天 · 1月5日" (1天后).
        let upcomingFromTomorrow = model.calendarUpcomingPremieres(after: sunJan4, referenceToday: satJan3)
        #expect(upcomingFromTomorrow.map(\.subject.id) == [swordMaster.id])
        #expect(upcomingFromTomorrow[0].daysUntil == 2)
        #expect(upcomingFromTomorrow[0].dateLabel == "后天 · 1月5日")
        #expect(upcomingFromTomorrow[0].scheduleBadgeText == "后天 · 1月5日 00:05 首播")

        // 4. Unified Detail header/archive air date string aligns Japan 30h "2099-01-04" -> Beijing "2099-01-05".
        #expect(model.effectiveAirDateString(for: swordMaster) == "2099-01-05")
        #expect(model.broadcastCalendar.timeZone.identifier == "Asia/Shanghai")

        // 5. Reminder slot prevents early weekly misfire before premiere and supports AniList-only fallback.
        let prePremiereSlot = try #require(model.resolvedReminderSlot(for: swordMaster, now: satJan3))
        #expect(prePremiereSlot.clockTime == "00:05")
        #expect(prePremiereSlot.isoWeekday == 1)
        #expect(prePremiereSlot.oneShotPremiereFireDate(after: satJan3) == monJan5At0005)
        #expect(prePremiereSlot.oneShotPremiereFireDate(after: monJan5At0005) == nil)

        // AniList-only show (no bgmlist slot) still produces a valid reminder slot.
        let aniOnlyShow = Subject(
            id: "bgm-5002", bgmSubjectId: 5002, title: "仅 AniList 番剧", originalTitle: "AniList Only Show",
            tagline: "", synopsis: "", year: 2099, season: "2099冬", genres: [],
            posterAsset: nil, backdropAsset: nil, accentHex: "#3C5E8C", rating: 7.5,
            totalEpisodes: 12, weekday: 2, broadcastTime: "",
            followState: .planned, updateState: .scheduled, isSeasonPick: false,
            airDate: nil
        )
        model.catalogSubjects[aniOnlyShow.id] = aniOnlyShow
        model.catalogDays[3] = [aniOnlyShow.id]
        let tueJan6At2130 = try #require(DateComponents(calendar: bj, timeZone: bj.timeZone, year: 2099, month: 1, day: 6, hour: 21, minute: 30).date)
        model.calendarAniListSnapshot = AniListScheduleSnapshot(
            windowStart: satJan3,
            windowEnd: monJan12At0005,
            episodes: [
                AniListAiringEpisode(
                    mediaID: 88001,
                    episode: 1,
                    airingAt: tueJan6At2130,
                    titleNative: "AniList Only Show",
                    titleRomaji: "AniList Only Show",
                    titleEnglish: nil,
                    synonyms: []
                )
            ]
        )
        model.calendarAniListIndexCache = nil
        let aniSlot = try #require(model.resolvedReminderSlot(for: aniOnlyShow, now: satJan3))
        #expect(aniSlot.isoWeekday == 2)
        #expect(aniSlot.clockTime == "21:30")
        #expect(aniSlot.oneShotPremiereFireDate(after: satJan3) == tueJan6At2130)
    }
}
