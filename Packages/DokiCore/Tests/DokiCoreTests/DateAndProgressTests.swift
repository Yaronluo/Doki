import Foundation
import Testing
@testable import DokiCore

@Suite("Date labels and progress edge cases")
struct DateAndProgressTests {
    private var shanghai: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    @Test("Chinese date labels keep the month and day")
    func chineseDateLabels() throws {
        let date = try #require(shanghai.date(from: DateComponents(year: 2026, month: 9, day: 21, hour: 12)))
        #expect(DokiDate.shortDate(date, calendar: shanghai) == "9月21日")
        let later = try #require(shanghai.date(byAdding: .day, value: 10, to: date))
        #expect(DokiDate.dayLabel(date, relativeTo: later, calendar: shanghai) == "9月21日 星期一")
    }

    @Test("A 24:00 broadcast lands on the next calendar day")
    func midnightBroadcast() throws {
        // 2026-09-21 is a Monday; demo-subject-10 broadcasts at 24:00.
        let monday = try #require(shanghai.date(from: DateComponents(year: 2026, month: 9, day: 21, hour: 22)))
        let library = DemoLibrary(referenceDate: monday, calendar: shanghai)
        let subject = try #require(library.subjects.first { $0.id == "demo-subject-10" })
        let episode = try #require(library.episodes(for: subject).first { $0.number == 7 })
        let airDate = try #require(episode.airDate)
        let components = shanghai.dateComponents([.month, .day, .hour], from: airDate)
        #expect(components.day == 22)
        #expect(components.hour == 0)
        #expect(!library.airingEntries(on: monday, calendar: shanghai).contains {
            $0.subject.id == subject.id && $0.episode.number == 7
        })
    }

    @Test("A date-only airdate keeps its day outside UTC+8")
    func dateOnlyAirDate() throws {
        let data = Data(#"{"id":1,"sort":1,"name":"试验","name_cn":"试验","airdate":"2026-10-01"}"#.utf8)
        let episode = try JSONDecoder().decode(CatalogEpisode.self, from: data).episode(subjectID: "bgm-1")
        let airDate = try #require(episode.airDate)
        var losAngeles = Calendar(identifier: .gregorian)
        losAngeles.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        #expect(DokiDate.shortDate(airDate, calendar: shanghai) == "10月1日")
        #expect(DokiDate.shortDate(airDate, calendar: losAngeles) == "10月1日")
    }

    @Test("Duplicate progress entries keep the newest sample")
    func duplicateProgressEntries() {
        let older = PlaybackPosition(
            subjectID: "s",
            episodeID: "e",
            positionSeconds: 10,
            durationSeconds: 100,
            updatedAt: Date(timeIntervalSince1970: 1)
        )
        let newer = PlaybackPosition(
            subjectID: "s",
            episodeID: "e",
            positionSeconds: 20,
            durationSeconds: 100,
            updatedAt: Date(timeIntervalSince1970: 2)
        )
        #expect(ProgressBook([older, newer]).position(for: "e")?.positionSeconds == 20)
        #expect(ProgressBook([newer, older]).position(for: "e")?.positionSeconds == 20)
    }
}
