import Foundation
import Testing
@testable import DokiCore

@Suite("Calendar completion policy")
struct CalendarCompletionPolicyTests {
    private static let beijing = DiscoveryPolicy.calendar

    private func makeDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 20, minute: Int = 30) -> Date {
        Self.beijing.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func makeSubject(
        id: Int = 624_923,
        totalEpisodes: Int = 12,
        declaredTotalEpisodes: Int? = 12
    ) -> Subject {
        Subject(
            id: "bgm-\(id)",
            bgmSubjectId: id,
            title: "测试新番",
            originalTitle: "Test Show",
            tagline: "",
            synopsis: "",
            year: 2026,
            season: "TV",
            genres: ["奇幻"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "8BB8C8",
            rating: 6.9,
            totalEpisodes: totalEpisodes,
            weekday: 2,
            broadcastTime: "时间未公布",
            followState: .watching,
            updateState: .scheduled,
            isSeasonPick: true,
            airDate: "2026-10-05",
            declaredTotalEpisodes: declaredTotalEpisodes
        )
    }

    private func makeWeeklyEpisodes(
        subjectID: String = "bgm-624923",
        count: Int,
        startSort: Int = 1,
        startYear: Int = 2026,
        startMonth: Int = 10,
        startDay: Int = 5,
        provisional: Bool = false
    ) -> [Episode] {
        let start = makeDate(startYear, startMonth, startDay, hour: 12, minute: 0)
        return (0..<count).map { offset in
            let date = Self.beijing.date(byAdding: .day, value: offset * 7, to: start)!
            let formatter = DateFormatter()
            formatter.calendar = Self.beijing
            formatter.timeZone = Self.beijing.timeZone
            formatter.dateFormat = "yyyy-MM-dd"
            let airStr = formatter.string(from: date)
            let sort = Double(startSort + offset)
            if provisional {
                return Episode.provisional(subjectID: subjectID, number: offset + 1, sort: sort, airDate: date)
            }
            return CatalogEpisode(
                id: 10_000 + offset,
                sort: sort,
                ep: Double(offset + 1),
                name: "Episode \(offset + 1)",
                airdate: airStr,
                duration: "00:23:40"
            ).episode(subjectID: subjectID)
        }
    }

    @Test func finished12EpisodeShowIsHiddenOnNextWeekButVisibleOnFinaleDay() {
        let subject = makeSubject(totalEpisodes: 12)
        // Ep 1 on 2026-10-05 ... Ep 12 on 2026-12-21
        let episodes = makeWeeklyEpisodes(count: 12)

        #expect(!CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: episodes,
            on: makeDate(2026, 12, 21),
            calendar: Self.beijing
        ), "Finale day itself must stay visible")

        #expect(!CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: episodes,
            on: makeDate(2026, 12, 22),
            calendar: Self.beijing
        ), "1-day boundary absorbs JST/CST post-midnight offset")

        #expect(CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: episodes,
            on: makeDate(2026, 12, 28),
            calendar: Self.beijing
        ), "Following week must filter out finished show")

        #expect(CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: episodes,
            on: makeDate(2027, 1, 4),
            calendar: Self.beijing
        ))
    }

    @Test func secondCourWithHighSortNumbersStillDetectsCompletion() {
        let subject = makeSubject(id: 900_001, totalEpisodes: 12)
        let episodes = makeWeeklyEpisodes(subjectID: subject.id, count: 12, startSort: 13)

        #expect(CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: episodes,
            on: makeDate(2026, 12, 28),
            calendar: Self.beijing
        ))
    }

    @Test func missingAirDateOrIncompleteListNeverHidesActiveShow() {
        let subject = makeSubject(totalEpisodes: 12)
        var withTBD = makeWeeklyEpisodes(count: 10)
        withTBD.append(CatalogEpisode(id: 20_011, sort: 11, ep: 11, name: "Ep 11", airdate: "").episode(subjectID: subject.id))
        withTBD.append(CatalogEpisode(id: 20_012, sort: 12, ep: 12, name: "Ep 12", airdate: nil).episode(subjectID: subject.id))

        #expect(!CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: withTBD,
            on: makeDate(2026, 12, 28),
            calendar: Self.beijing
        ))

        let onlyTen = makeWeeklyEpisodes(count: 10)
        #expect(!CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: onlyTen,
            on: makeDate(2026, 12, 28),
            calendar: Self.beijing
        ))
    }

    @Test func openEndedLongRunnerWithZeroTotalEpisodesIsNotHiddenByPastEpisodes() {
        let longRunner = makeSubject(id: 900_002, totalEpisodes: 0, declaredTotalEpisodes: 0)
        let episodes = makeWeeklyEpisodes(subjectID: longRunner.id, count: 12)

        #expect(!CalendarCompletionPolicy.isEnded(
            subject: longRunner,
            episodes: episodes,
            on: makeDate(2026, 12, 28),
            calendar: Self.beijing
        ))
    }

    @Test func bangumiEpsZeroWithTotalEpisodesFallbackNeverFalseFiltersOngoingShow() {
        // Real regression case (bgm-390200): Bangumi returns eps=0 (unknown total)
        // and total_episodes=1 (only 1 episode entered in DB so far).
        let catalogEntry = CatalogSubject(
            id: 390_200,
            type: 2,
            name: "列女战纪：女娲石记",
            name_cn: "列女战纪：女娲石记",
            summary: nil,
            date: "2026-10-05",
            air_date: nil,
            platform: "WEB",
            eps: 0,
            total_episodes: 1,
            images: nil,
            rating: nil,
            collection: nil,
            tags: nil,
            nsfw: false
        )
        let subject = catalogEntry.subject(weekday: 2)
        #expect(subject.totalEpisodes == 1)
        #expect(subject.declaredTotalEpisodes == 0)

        let oneEpisode = makeWeeklyEpisodes(subjectID: subject.id, count: 1)
        #expect(!CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: oneEpisode,
            on: makeDate(2026, 12, 28),
            calendar: Self.beijing
        ), "eps=0 must never trigger completion from total_episodes fallback")

        // Unverified legacy cache (declaredTotalEpisodes == nil) also stays conservative.
        let unverified = makeSubject(id: 390_201, totalEpisodes: 12, declaredTotalEpisodes: nil)
        let twelveEpisodes = makeWeeklyEpisodes(subjectID: unverified.id, count: 12)
        #expect(!CalendarCompletionPolicy.isEnded(
            subject: unverified,
            episodes: twelveEpisodes,
            on: makeDate(2026, 12, 28),
            calendar: Self.beijing
        ))

        // Sparse /calendar merge preserves previously confirmed eps=12.
        let detailEntry = CatalogSubject(
            id: 511_936,
            type: 2,
            name: "罗梅莉亚战记",
            name_cn: "罗梅莉亚战记",
            summary: nil,
            date: "2026-10-05",
            air_date: nil,
            platform: "TV",
            eps: 12,
            total_episodes: 14,
            images: nil,
            rating: nil,
            collection: nil,
            tags: nil,
            nsfw: false
        )
        let detailed = detailEntry.subject(weekday: 2)
        #expect(detailed.declaredTotalEpisodes == 12)
        let sparseCalendarEntry = CatalogSubject(
            id: 511_936,
            type: 2,
            name: "罗梅莉亚战记",
            name_cn: "罗梅莉亚战记",
            summary: nil,
            date: nil,
            air_date: "2026-10-05",
            platform: nil,
            eps: nil,
            total_episodes: nil,
            images: nil,
            rating: nil,
            collection: nil,
            tags: nil,
            nsfw: false
        )
        let merged = sparseCalendarEntry.subject(weekday: 2, fallback: detailed)
        #expect(merged.declaredTotalEpisodes == 12)
        #expect(CalendarCompletionPolicy.isEnded(
            subject: merged,
            episodes: makeWeeklyEpisodes(subjectID: merged.id, count: 12),
            on: makeDate(2026, 12, 28),
            calendar: Self.beijing
        ))
    }

    @Test func provisionalEpisodesNeverTriggerCompletion() {
        let subject = makeSubject(totalEpisodes: 12)
        let provisional = makeWeeklyEpisodes(count: 12, provisional: true)

        #expect(!CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: provisional,
            on: makeDate(2026, 12, 28),
            calendar: Self.beijing
        ))
    }

    @Test func officialEpisodeOnTargetDayOverridesStaleTMDBAndBgmlistEnd() {
        let subject = makeSubject(totalEpisodes: 13)
        // Ep 13 airs 2026-12-28
        let episodes = makeWeeklyEpisodes(count: 13)
        let staleBgmlistEnd = makeDate(2026, 12, 21, hour: 21, minute: 0)
        let staleTMDB = TMDBAiring(fetchedOn: "2026-12-22", showEnded: true)

        #expect(!CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: episodes,
            tmdbAiring: staleTMDB,
            bgmlistEndDate: staleBgmlistEnd,
            on: makeDate(2026, 12, 28),
            calendar: Self.beijing
        ))
        #expect(CalendarCompletionPolicy.hasConfirmedEpisodeOnOrAfter(
            episodes: episodes,
            date: makeDate(2026, 12, 28),
            calendar: Self.beijing
        ))
    }

    @Test func explicitBgmlistEndAndTMDBAiringFallbackHideFinishedShowBeforeEpisodesLoad() {
        let subject = makeSubject(totalEpisodes: 12)
        let bgmlistEnd = makeDate(2026, 12, 21, hour: 21, minute: 0)

        #expect(!CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: [],
            bgmlistEndDate: bgmlistEnd,
            on: makeDate(2026, 12, 21),
            calendar: Self.beijing
        ))
        #expect(CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: [],
            bgmlistEndDate: bgmlistEnd,
            on: makeDate(2026, 12, 28),
            calendar: Self.beijing
        ))

        let seasonDates = (0..<12).map { offset -> String? in
            let d = Self.beijing.date(byAdding: .day, value: offset * 7, to: makeDate(2026, 10, 5, hour: 12, minute: 0))!
            let f = DateFormatter()
            f.calendar = Self.beijing
            f.timeZone = Self.beijing.timeZone
            f.dateFormat = "yyyy-MM-dd"
            return f.string(from: d)
        }
        let tmdbBySeason = TMDBAiring(fetchedOn: "2026-12-22", showEnded: false, seasonAirDates: seasonDates)
        #expect(CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: [],
            tmdbAiring: tmdbBySeason,
            on: makeDate(2026, 12, 28),
            calendar: Self.beijing
        ))
        #expect(!CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: [],
            tmdbAiring: tmdbBySeason,
            on: makeDate(2026, 12, 21),
            calendar: Self.beijing
        ))

        let tmdbEndedOnly = TMDBAiring(fetchedOn: "2026-12-27", showEnded: true, seasonAirDates: nil)
        #expect(!CalendarCompletionPolicy.isEnded(
            subject: subject,
            episodes: [],
            tmdbAiring: tmdbEndedOnly,
            on: makeDate(2026, 12, 28),
            calendar: Self.beijing
        ), "Dateless TMDB showEnded alone must not hide a calendar entry")
    }

    @Test func bgmlistScheduleEndDatesPrefersNewestAnchor() {
        let schedule = BgmlistSchedule(items: [
            .init(
                title: "Finished Show",
                begin: "2026-10-05T12:30:00.000Z",
                broadcast: "R/2026-10-05T12:30:00.000Z/P7D",
                end: "2026-12-21T13:00:00.000Z",
                sites: [.init(site: "bangumi", id: "624923")]
            ),
            .init(
                title: "Re-run Old",
                begin: "2025-10-05T12:30:00.000Z",
                broadcast: "R/2025-10-05T12:30:00.000Z/P7D",
                end: "2025-12-21T13:00:00.000Z",
                sites: [.init(site: "bangumi", id: "700001")]
            ),
            .init(
                title: "Re-run Active",
                begin: "2026-10-05T12:30:00.000Z",
                broadcast: "R/2026-10-05T12:30:00.000Z/P7D",
                end: "",
                sites: [.init(site: "bangumi", id: "700001")]
            ),
        ])

        let ends = schedule.endDates()
        #expect(ends[624_923] != nil)
        #expect(ends[700_001] == nil, "Newer active entry without end must override older ended run")
    }
}
