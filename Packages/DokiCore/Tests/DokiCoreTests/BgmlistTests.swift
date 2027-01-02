import Foundation
import Testing
@testable import DokiCore

@Suite("bgmlist weekly airing clock")
struct BgmlistTests {
    private func schedule(_ items: String) throws -> BgmlistSchedule {
        try JSONDecoder().decode(BgmlistSchedule.self, from: Data(items.utf8))
    }

    @Test("Converts the UTC anchor to a Beijing weekly clock")
    func beijingClock() throws {
        let value = try schedule(#"""
        {"items":[{"broadcast":"R/2026-10-04T07:30:00.000Z/P7D","end":"","sites":[{"site":"bangumi","id":"548156"}]}]}
        """#)
        let airing = try #require(value.airings(asOf: Date(timeIntervalSince1970: 1_800_000_000))[548156])
        #expect(airing.weekday == 7)
        #expect(airing.clockTime == "15:30")
        #expect(airing.label(for: 7) == "15:30 播出")
        #expect(airing.label(for: 1) == "周日 15:30 播出")
        #expect(airing.shortLabel(for: 7) == "15:30")
        #expect(airing.sortMinutes(for: 7) == 15 * 60 + 30)
    }

    @Test("After-midnight slots keep the actual weekday in the label")
    func midnight() throws {
        let value = try schedule(#"""
        {"items":[{"broadcast":"R/2026-10-11T16:15:00.000Z/P7D","sites":[{"site":"bangumi","id":"1"}]}]}
        """#)
        let airing = try #require(value.airings(asOf: Date(timeIntervalSince1970: 1_800_000_000))[1])
        #expect(airing.weekday == 1)
        #expect(airing.clockTime == "00:15")
        #expect(airing.label(for: 7) == "周一 00:15 播出")
        #expect(airing.shortLabel(for: 7) == "周一 00:15")
        #expect(airing.sortMinutes(for: 7) == 24 * 60 + 15)
    }

    @Test("ISO offset anchors and duplicate IDs pick the later anchor")
    func offsetsAndDuplicates() throws {
        let value = try schedule(#"""
        {"items":[
          {"broadcast":"R/2026-10-04T23:30:00+09:00/P7D","sites":[{"site":"bangumi","id":"2"}]},
          {"broadcast":"R/2026-10-11T23:30:00+09:00/P7D","sites":[{"site":"bangumi","id":"2"}]},
          {"broadcast":"R/2026-10-04T23:30:00+09:00/P7D","sites":[{"site":"other","id":"2"}]}
        ]}
        """#)
        let airing = try #require(value.airings(asOf: Date(timeIntervalSince1970: 1_800_000_000))[2])
        let expected = try #require(ISO8601DateFormatter().date(from: "2026-10-11T23:30:00+09:00"))
        #expect(airing.anchor == expected)
    }

    @Test("Rejects irregular cadence, missing anchors and missing Bangumi IDs")
    func rejectsUnreliable() throws {
        let value = try schedule(#"""
        {"items":[
          {"broadcast":"R/2026-10-04T07:30:00Z/P1W","sites":[{"site":"bangumi","id":"1"}]},
          {"broadcast":"2026-10-04T07:30:00Z","sites":[{"site":"bangumi","id":"2"}]},
          {"broadcast":"R/not-a-date/P7D","sites":[{"site":"bangumi","id":"3"}]},
          {"broadcast":"R/2026-10-04T07:30:00Z/P7D","sites":[{"site":"other","id":"4"}]},
          {"broadcast":"R/2026-10-04T07:30:00Z/P7D","sites":[{"site":"bangumi","id":"not-an-int"}]}
        ]}
        """#)
        #expect(value.airings(asOf: Date(timeIntervalSince1970: 1_800_000_000)).isEmpty)
    }

    @Test("Ended slots are excluded by default and retained for reminders")
    func ended() throws {
        let value = try schedule(#"""
        {"items":[{"broadcast":"R/2026-10-04T07:30:00Z/P7D","end":"2026-10-25T00:00:00Z","sites":[{"site":"bangumi","id":"9"}]}]}
        """#)
        let now = try #require(ISO8601DateFormatter().date(from: "2026-11-08T00:00:00Z"))
        #expect(value.airings(asOf: now)[9] == nil)
        #expect(value.airings(asOf: now, includeEnded: true)[9] != nil)
    }

    @Test("Client requests the anonymous bgmlist on-air endpoint")
    func clientRequest() async throws {
        let expected = try schedule(#"""
        {"items":[{"broadcast":"R/2026-10-04T07:30:00Z/P7D","sites":[{"site":"bangumi","id":"1"}]}]}
        """#)
        let http = DirectHTTP { request, _ in
            #expect(request.url == DirectBgmlistClient.endpoint)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            return DirectResponse(data: try! JSONEncoder().encode(expected), status: 200, url: request.url!)
        }
        let value = try await DirectBgmlistClient(http: http).schedule()
        #expect(value.items.count == 1)
    }

    @Test("Seasonal archive merging combines onair and current quarter with begin timestamps")
    func seasonalMergeAndBeginDates() async throws {
        let onair = try schedule(#"""
        {"items":[{"begin":"2026-10-04T07:30:00Z","broadcast":"R/2026-10-04T07:30:00Z/P7D","sites":[{"site":"bangumi","id":"1"}]}]}
        """#)
        let q1 = try schedule(#"""
        {"items":[{"title":"新番A","begin":"2027-01-09T15:30:00Z","broadcast":"R/2027-01-09T15:30:00Z/P7D","sites":[{"site":"bangumi","id":"99"}]}]}
        """#)
        let jan2 = try #require(ISO8601DateFormatter().date(from: "2027-01-02T09:00:00Z"))
        let endpoints = DirectBgmlistClient.relevantArchiveEndpoints(for: jan2)
        #expect(endpoints.contains(DirectBgmlistClient.archiveEndpoint(year: 2027, quarter: 1)))
        #expect(endpoints.contains(DirectBgmlistClient.archiveEndpoint(year: 2026, quarter: 4)))

        let http = DirectHTTP { request, _ in
            if request.url == DirectBgmlistClient.endpoint {
                return DirectResponse(data: try! JSONEncoder().encode(onair), status: 200, url: request.url!)
            }
            if request.url == DirectBgmlistClient.archiveEndpoint(year: 2027, quarter: 1) {
                return DirectResponse(data: try! JSONEncoder().encode(q1), status: 200, url: request.url!)
            }
            return DirectResponse(data: Data(), status: 404, url: request.url!)
        }
        let merged = try await DirectBgmlistClient(http: http).fullSchedule(asOf: jan2)
        let airings = merged.airings(asOf: jan2)
        #expect(airings[1]?.clockTime == "15:30")
        #expect(airings[99]?.clockTime == "23:30")
        #expect(airings[99]?.weekday == 6)
        #expect(airings[99]?.begin != nil)
        #expect(merged.beginDates()[99] == airings[99]?.begin)
    }

    @Test("AniList GraphQL client decodes paginated episodes and matcher links subjects")
    func aniListClientAndMatcher() async throws {
        let json = #"""
        {
          "data": {
            "Page": {
              "pageInfo": { "hasNextPage": false },
              "airingSchedules": [
                {
                  "airingAt": 1799485200,
                  "episode": 1,
                  "media": {
                    "id": 180001,
                    "idMal": 59001,
                    "title": { "native": "あかね噺 第2期", "romaji": "Akane-banashi 2nd Season", "english": "Akane-banashi Season 2" },
                    "synonyms": ["落语朱音 第二季"]
                  }
                }
              ]
            }
          }
        }
        """#
        let http = DirectHTTP { request, _ in
            #expect(request.url == DirectAniListScheduleClient.endpoint)
            #expect(request.httpMethod == "POST")
            return DirectResponse(data: Data(json.utf8), status: 200, url: request.url!)
        }
        let start = Date(timeIntervalSince1970: 1_798_800_000)
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        let snap = try await DirectAniListScheduleClient(http: http).schedule(from: start, to: end)
        #expect(snap.episodes.count == 1)
        #expect(snap.episodes[0].episode == 1)

        let subject = Subject(
            id: "bgm-662388",
            bgmSubjectId: 662_388,
            title: "落语朱音 第二季",
            originalTitle: "あかね噺 第2期",
            tagline: "",
            synopsis: "",
            year: 2027,
            season: "2027 冬",
            genres: [],
            posterAsset: "p",
            backdropAsset: "b",
            accentHex: "#ffffff",
            rating: 8.0,
            totalEpisodes: 12,
            weekday: 6,
            broadcastTime: "时间未公布",
            followState: .planned,
            updateState: .scheduled,
            isSeasonPick: false
        )
        let indexed = AniListSubjectMatcher.indexBySubject(episodes: snap.episodes, subjects: [subject])
        #expect(indexed[subject.id]?.first?.episode == 1)
    }
}

@Suite("bgmlist live feed")
struct BgmlistLiveTests {
    @Test("Live anonymous on-air feed decodes and has weekly clocks", .enabled(if: ProcessInfo.processInfo.environment["DOKI_LIVE_BGMLIST"] == "1"))
    func liveFeed() async throws {
        let schedule = try await DirectBgmlistClient().schedule()
        let airings = schedule.airings(asOf: .now)
        #expect(schedule.items.count > 50)
        #expect(airings.count > 50)
        #expect(airings[548156]?.clockTime == "15:30")
        print("BGMLIST_LIVE items=\(schedule.items.count) airings=\(airings.count)")
    }
}
