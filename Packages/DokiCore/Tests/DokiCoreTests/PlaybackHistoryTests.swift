import Foundation
import Testing
@testable import DokiCore

struct PlaybackHistoryTests {
    @Test func mergeKeepsTheNewerCheckpoint() {
        let old = PlaybackPosition(subjectID: "bgm-1", episodeID: "bgm-ep-2",
                                   positionSeconds: 100, durationSeconds: 1_440,
                                   updatedAt: Date(timeIntervalSince1970: 10))
        let new = PlaybackPosition(subjectID: "bgm-1", episodeID: "bgm-ep-2",
                                   positionSeconds: 300, durationSeconds: 1_440,
                                   updatedAt: Date(timeIntervalSince1970: 20))
        var book = ProgressBook([old])
        book.merge(ProgressBook([new]))
        #expect(book.position(for: "bgm-ep-2")?.positionSeconds == 300)
        book.merge(ProgressBook([old]))
        #expect(book.position(for: "bgm-ep-2")?.positionSeconds == 300)
    }

    @Test func pruneKeepsTheNewestEntryPerSubject() {
        var book = ProgressBook()
        for index in 0..<10 {
            book.record(subjectID: index < 5 ? "bgm-a" : "bgm-b",
                        episodeID: "bgm-ep-\(index)",
                        positionSeconds: 100,
                        durationSeconds: 1_440,
                        at: Date(timeIntervalSince1970: Double(index)))
        }
        book.prune(limit: 3)
        #expect(book.positions.count == 3)
        #expect(book.position(for: "bgm-ep-9") != nil)
        #expect(book.position(for: "bgm-ep-4") != nil)
        #expect(book.position(for: "bgm-ep-0") == nil)
    }

    @Test func nearEndIsNotResumableButStillRetained() {
        let entry = PlaybackPosition(subjectID: "bgm-1", episodeID: "bgm-ep-2",
                                     positionSeconds: 1_438, durationSeconds: 1_440)
        let book = ProgressBook([entry])
        #expect(book.position(for: "bgm-ep-2") != nil)
        #expect(PlaybackProgressPolicy.resumePosition(position: 1_438, duration: 1_440) == 0)
        #expect(entry.isWatched)
    }

    @Test func groupingUsesTodayAndYesterdayLabels() {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let today = PlaybackPosition(subjectID: "a", episodeID: "e1",
                                     positionSeconds: 10, durationSeconds: 100, updatedAt: now)
        let yesterday = PlaybackPosition(subjectID: "b", episodeID: "e2",
                                         positionSeconds: 10, durationSeconds: 100,
                                         updatedAt: now.addingTimeInterval(-86_400))
        let items = [today, yesterday].map {
            PlaybackHistoryItem(entry: $0, subject: nil, episode: nil, watched: false)
        }
        let days = PlaybackHistoryGrouping.days(items, calendar: calendar, now: now)
        #expect(days.count == 2)
        #expect(days[0].title == "今天")
        #expect(days[1].title == "昨天")
    }
}

extension PlaybackHistoryTests {
    @Test func oldCollectionPagesWithoutEpisodeCountStillDecode() throws {
        let json = #"{"total":1,"data":[{"subject_id":42,"type":3,"subject":{"id":42,"type":2,"name":"Synthetic"}}]}"#
        let page = try JSONDecoder().decode(AccountCollectionPage.self, from: Data(json.utf8))
        #expect(page.data.count == 1)
        #expect(page.data[0].ep_status == nil)
        #expect(page.data[0].subject_id == 42)
    }
}

extension PlaybackHistoryTests {
    private func entry(_ id: String, subject: String = "bgm-1", position: Double, duration: Double = 1_440,
                       number: Int = 2) -> PlaybackPosition {
        PlaybackPosition(subjectID: subject, episodeID: id, positionSeconds: position,
                         durationSeconds: duration, episodeNumber: number)
    }

    private func episode(_ number: Int, sort: Double? = nil, subject: String = "bgm-1",
                         id: String? = nil) -> Episode {
        Episode(id: id ?? "bgm-ep-\(number)", bgmEpisodeId: number, subjectID: subject,
                number: number, sort: sort ?? Double(number), title: "第 \(number) 话",
                synopsis: "", durationSeconds: 1_440, airDate: nil, availability: .unavailable)
    }

    @Test func defaultActionTargetsTheRowsOwnChapter() {
        let resumable = PlaybackHistoryItem(entry: entry("bgm-ep-2", position: 522), subject: nil,
                                            episode: nil, watched: false)
        #expect(resumable.primaryAction == .resume(522))
        #expect(resumable.primaryActionTitle == "继续播放")
        #expect(resumable.primaryAction.startSeconds == 522)

        let finished = PlaybackHistoryItem(entry: entry("bgm-ep-3", position: 1_438), subject: nil,
                                           episode: nil, watched: true)
        #expect(finished.primaryAction == .rewatch)
        #expect(finished.primaryActionTitle == "重看本集")
        #expect(finished.primaryAction.startSeconds == 0)
        #expect(finished.ownEpisodeID == "bgm-ep-3")

        let untouched = PlaybackHistoryItem(entry: entry("bgm-ep-4", position: 0), subject: nil,
                                            episode: nil, watched: false)
        #expect(untouched.primaryAction == .restart)
        #expect(untouched.primaryActionTitle == "从头播放")
    }

    @Test func nearEndWithoutWatchedFlagStillRewatches() {
        let item = PlaybackHistoryItem(entry: entry("bgm-ep-5", position: 1_439), subject: nil,
                                       episode: nil, watched: false)
        #expect(item.primaryAction == .rewatch)
    }

    @Test func nextEpisodeRequiresContinuousNumbering() {
        let item = PlaybackHistoryItem(entry: entry("bgm-ep-2", position: 100), subject: nil,
                                       episode: episode(2), watched: false)
        let episodes = [episode(1), episode(2), episode(3, sort: 3)]
        #expect(PlaybackHistoryNavigation.nextEpisode(after: item, in: episodes)?.number == 3)

        // A gap (chapter 4 is really the next file) is not an implied "next".
        let gapped = [episode(1), episode(2), episode(4, sort: 4)]
        #expect(PlaybackHistoryNavigation.nextEpisode(after: item, in: gapped) == nil)

        // A special with a nearby sort but unrelated numbering is not next.
        let special = [episode(1), episode(2), episode(99, sort: 2.5)]
        #expect(PlaybackHistoryNavigation.nextEpisode(after: item, in: special) == nil)

        // Another subject's episode never becomes this row's next chapter.
        let other = [episode(1), episode(2), episode(3, subject: "bgm-9")]
        #expect(PlaybackHistoryNavigation.nextEpisode(after: item, in: other) == nil)

        // The last chapter has no next action at all.
        let last = PlaybackHistoryItem(entry: entry("bgm-ep-3", position: 100), subject: nil,
                                       episode: episode(3), watched: false)
        #expect(PlaybackHistoryNavigation.nextEpisode(after: last, in: episodes) == nil)
    }

    @Test func nextEpisodeUsesTheSnapshotWhenTheCatalogIsPruned() {
        let item = PlaybackHistoryItem(entry: entry("bgm-ep-2", position: 100), subject: nil,
                                       episode: nil, watched: false)
        #expect(PlaybackHistoryNavigation.nextEpisode(after: item, in: [episode(1), episode(2), episode(3)])?.number == 3)
    }

    @Test func mergeBySubjectCollapsesMultipleEpisodesAndCrossDayHistoryIntoOneGroupPerShow() {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // Reproduces user's exact scenario:
        // Show A: Ep 10 (resumable, today 01:57) + Ep 9 (watched, today 01:50)
        // Show B: Ep 9 (watched, today 00:37) + Ep 1 (watched, yesterday 23:05)
        let a10 = PlaybackPosition(subjectID: "bgm-a", episodeID: "ep-a10", positionSeconds: 3, durationSeconds: 1_501,
                                   updatedAt: now, subjectTitle: "为美好的世界献上祝福！", episodeNumber: 10)
        let a9 = PlaybackPosition(subjectID: "bgm-a", episodeID: "ep-a9", positionSeconds: 1_490, durationSeconds: 1_500,
                                  updatedAt: now.addingTimeInterval(-420), subjectTitle: "为美好的世界献上祝福！", episodeNumber: 9)
        let b9 = PlaybackPosition(subjectID: "bgm-b", episodeID: "ep-b9", positionSeconds: 1_420, durationSeconds: 1_440,
                                  updatedAt: now.addingTimeInterval(-3_600), subjectTitle: "跟班×服务", episodeNumber: 9)
        let b1 = PlaybackPosition(subjectID: "bgm-b", episodeID: "ep-b1", positionSeconds: 1_430, durationSeconds: 1_440,
                                  updatedAt: now.addingTimeInterval(-86_400), subjectTitle: "跟班×服务", episodeNumber: 1)

        let rawItems = [
            PlaybackHistoryItem(entry: a10, subject: nil, episode: nil, watched: false),
            PlaybackHistoryItem(entry: a9, subject: nil, episode: nil, watched: true),
            PlaybackHistoryItem(entry: b9, subject: nil, episode: nil, watched: true),
            PlaybackHistoryItem(entry: b1, subject: nil, episode: nil, watched: true),
        ]

        let merged = PlaybackHistoryGrouping.mergeBySubject(rawItems)
        #expect(merged.count == 2)

        #expect(merged[0].subjectID == "bgm-a")
        #expect(merged[0].latest.entry.episodeID == "ep-a10")
        #expect(merged[0].episodeCount == 2)
        #expect(merged[0].olderEpisodes.map(\.entry.episodeID) == ["ep-a9"])
        #expect(merged[0].isResumable == true)
        #expect(merged[0].isWatchedOrNearEnd == false)
        #expect(merged[0].recordCountText == "共 2 话")

        #expect(merged[1].subjectID == "bgm-b")
        #expect(merged[1].latest.entry.episodeID == "ep-b9")
        #expect(merged[1].episodeCount == 2)
        #expect(merged[1].olderEpisodes.map(\.entry.episodeID) == ["ep-b1"])
        #expect(merged[1].isResumable == false)
        #expect(merged[1].isWatchedOrNearEnd == true)

        // Show B's yesterday episode folds under today's group so "昨天" does not duplicate Show B.
        let days = PlaybackHistoryGrouping.days(merged, calendar: calendar, now: now)
        #expect(days.count == 1)
        #expect(days[0].title == "今天")
        #expect(days[0].items.map(\.subjectID) == ["bgm-a", "bgm-b"])
    }
}
