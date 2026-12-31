import XCTest
import Foundation
import DokiCore
@testable import Doki
@testable import DokiAppCore

/// TV-PAGES-IMPL-001 model rules: collection state, episode watched state and
/// local playback seconds are separate facts. A completed work must never be
/// presented as an unstarted first episode, and category widths must fit real
/// three-digit counts.
@MainActor
final class TVPagesModelTests: XCTestCase {
    private func fixtureModel() -> AppModel {
        let app = AppModel(defaults: UserDefaults(suiteName: "doki.pages.\(UUID().uuidString)")!)
        app.usesFixtures = true
        return app
    }

    private func entry(
        _ subject: Subject,
        follow: Subject.FollowState,
        latest: PlaybackPosition? = nil,
        resumeEpisode: Episode? = nil,
        nextEpisode: Episode? = nil,
        totalEpisodes: Int? = nil,
        watchedCount: Int? = nil
    ) -> LibraryEntry {
        LibraryEntry(
            subject: subject,
            follow: follow,
            latest: latest,
            activityAt: latest?.updatedAt ?? .distantPast,
            resumeEpisode: resumeEpisode,
            nextEpisode: nextEpisode,
            totalEpisodes: totalEpisodes,
            watchedCount: watchedCount,
            isToday: false
        )
    }

    func testCompletedWorkWithoutLocalRecordStaysCompleted() {
        let app = fixtureModel()
        defer { app.contentStore.clear() }
        let subject = app.library.subjects.first { $0.followState == .completed }!
        let episode = app.library.episodes(for: subject).first
        let completed = entry(subject, follow: .completed, nextEpisode: episode,
                              totalEpisodes: 12, watchedCount: 0)

        XCTAssertEqual(completed.playCommandTitle, "重温第 1 话",
                       "Starting episode one is an explicit rewatch, never an automatic resume")
        XCTAssertTrue(completed.wantsExplicitStart)
        XCTAssertEqual(completed.statusLine, "已看完 · 全 12 话")
        XCTAssertTrue(completed.accessibilityLine.contains("已看"))
        XCTAssertFalse(completed.accessibilityLine.contains("第 1 话"))
        XCTAssertFalse(completed.accessibilityLine.contains("已看 0"))
        XCTAssertTrue(completed.showsCompletedBadge(in: .completed))
        XCTAssertFalse(completed.showsCompletedBadge(in: .all),
                       "Mixed walls keep a quiet checkmark instead of a full badge")
    }

    func testCompletedWorkWithoutEpisodeFactsDoesNotInventWatchedCount() {
        let app = fixtureModel()
        defer { app.contentStore.clear() }
        let subject = app.library.subjects.first { $0.followState == .completed }!
        let completed = entry(subject, follow: .completed, totalEpisodes: nil, watchedCount: 0)
        XCTAssertEqual(completed.statusLine, "已看完",
                       "Missing episode totals still name the collection state, never 已看 0/12")
        XCTAssertEqual(completed.accessibilityLine, "\(subject.title)，已看，已看完")
    }

    func testWatchingWorkWithLocalCheckpointNamesTheStoppedEpisode() {
        let app = fixtureModel()
        defer { app.contentStore.clear() }
        let subject = app.library.subjects.first { $0.followState == .watching }!
        let episodes = app.library.episodes(for: subject)
        let episode = episodes[4]
        let latest = PlaybackPosition(
            subjectID: subject.id,
            episodeID: episode.id,
            positionSeconds: 312,
            durationSeconds: 1_440,
            updatedAt: .now,
            sourceID: "fixture"
        )
        let watching = entry(subject, follow: .watching, latest: latest, resumeEpisode: episode,
                             nextEpisode: episodes[5], totalEpisodes: 12, watchedCount: 3)
        XCTAssertEqual(watching.statusLine, "看到第 5 话")
        XCTAssertEqual(watching.playCommandTitle, "继续播放")
        XCTAssertFalse(watching.wantsExplicitStart)
    }

    func testPlannedWorkDoesNotClaimEpisodeOneInTheCard() {
        let app = fixtureModel()
        defer { app.contentStore.clear() }
        let subject = app.library.subjects.first { $0.followState == .planned }!
        let planned = entry(subject, follow: .planned, totalEpisodes: 12)
        XCTAssertEqual(planned.statusLine, "想看")
        XCTAssertFalse(planned.accessibilityLine.contains("第 1 话"))
        XCTAssertTrue(planned.resumeFraction == nil)
    }

    func testPlannedWorkWithLocalCheckpointShowsProgressInStatusLine() {
        let app = fixtureModel()
        defer { app.contentStore.clear() }
        let subject = app.library.subjects.first { $0.followState == .planned }!
        let episodes = app.library.episodes(for: subject)
        let episode = episodes[1]
        let latest = PlaybackPosition(
            subjectID: subject.id,
            episodeID: episode.id,
            positionSeconds: 320,
            durationSeconds: 1_440,
            updatedAt: .now,
            sourceID: "fixture"
        )
        let planned = entry(subject, follow: .planned, latest: latest, resumeEpisode: episode,
                            nextEpisode: episodes[2], totalEpisodes: 12, watchedCount: 1)
        XCTAssertEqual(planned.statusLine, "想看 · 看到第 \(episode.number) 话")
    }

    func testLibraryTitleSortIsAlphabeticalAndOpenLibraryJumpsFilter() {
        let app = fixtureModel()
        defer { app.contentStore.clear() }
        app.libraryFilter = .all
        app.librarySort = .title
        let titles = app.libraryEntries().map(\.subject.title)
        let sorted = titles.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        XCTAssertEqual(titles, sorted)
        app.selectedTab = .profile
        app.openLibrary(filter: .watching)
        XCTAssertEqual(app.selectedTab, .library)
        XCTAssertEqual(app.libraryFilter, .watching)
        XCTAssertEqual(app.libraryFocusID, LibraryFocus.filterID(.watching))
    }

    func testLibraryActivitySortAppliesCollectionTimestampsAcrossCategories() throws {
        let app = fixtureModel()
        defer { app.contentStore.clear() }
        app.libraryFilter = .completed
        app.librarySort = .title
        let byTitle = app.libraryEntries().map(\.id)
        let newest = try XCTUnwrap(byTitle.last)
        app.accountCollectionUpdatedAt[newest] = Date(timeIntervalSince1970: 1_900_000_000)
        app.librarySort = .activity
        XCTAssertEqual(
            app.libraryEntries().first?.id,
            newest,
            "Explicit 最近活动 must honor collection updates for 已看 instead of forcing title order"
        )
    }

    func testWatchingWithoutCheckpointPrefersNextEpisodeLine() {
        let app = fixtureModel()
        defer { app.contentStore.clear() }
        let subject = app.library.subjects.first { $0.followState == .watching }!
        let episodes = app.library.episodes(for: subject)
        let watching = entry(subject, follow: .watching, nextEpisode: episodes.first,
                             totalEpisodes: 12, watchedCount: 0)
        XCTAssertEqual(watching.statusLine, "下一话 第 \(episodes[0].number) 话")
    }

    func testPausedAndDroppedCardsKeepDistinctLabels() {
        let app = fixtureModel()
        defer { app.contentStore.clear() }
        let subject = app.library.subjects.first!
        let episodes = app.library.episodes(for: subject)
        let episode = episodes[2]
        let latest = PlaybackPosition(
            subjectID: subject.id, episodeID: episode.id, positionSeconds: 320,
            durationSeconds: 1_440, updatedAt: .now, sourceID: "fixture"
        )
        let paused = entry(subject, follow: .paused, latest: latest, resumeEpisode: episode,
                           totalEpisodes: 12, watchedCount: 4)
        let dropped = entry(subject, follow: .dropped, latest: latest, resumeEpisode: episode,
                            totalEpisodes: 12, watchedCount: 4)
        XCTAssertEqual(paused.statusLine, "搁置 · 看到第 \(episode.number) 话")
        XCTAssertEqual(dropped.statusLine, "已抛弃 · 看到第 \(episode.number) 话")
        XCTAssertEqual(entry(subject, follow: .paused, totalEpisodes: 12, watchedCount: 4).statusLine,
                       "搁置 · 已看 4 / 12 话")
        XCTAssertEqual(entry(subject, follow: .dropped, totalEpisodes: 12, watchedCount: 4).statusLine,
                       "已抛弃 · 已看 4 / 12 话")
        XCTAssertEqual(entry(subject, follow: .paused).statusLine, "已搁置")
        XCTAssertEqual(entry(subject, follow: .dropped).statusLine, "已抛弃")
        XCTAssertNotEqual(LibraryFocus.filterID(.paused), LibraryFocus.filterID(.dropped))
        XCTAssertEqual(LibraryFilter.allCases.map(\.title), ["全部", "在看", "今日放送", "想看", "已看", "搁置", "抛弃"])
    }

    func testCategoryWidthsGrowForThreeDigitCountsAndFitOneRow() {
        let filters = LibraryFilter.allCases
        let base = filters.map { LibraryCategoryMetrics.width(for: $0, count: 2) }
        let large = filters.map { LibraryCategoryMetrics.width(for: $0, count: 999) }
        for (index, filter) in filters.enumerated() {
            XCTAssertGreaterThan(large[index], base[index],
                                 "\(filter.title) must widen for a three-digit count")
            let titleWidth = (filter.title as NSString).size(withAttributes: [.font: LibraryCategoryMetrics.titleFont]).width
            XCTAssertGreaterThanOrEqual(
                large[index],
                titleWidth + LibraryCategoryMetrics.horizontalPadding * 2,
                "\(filter.title) must reserve its whole title plus padding"
            )
        }
        XCTAssertEqual(LibraryCategoryMetrics.countText(999), "999")
        XCTAssertEqual(LibraryCategoryMetrics.countText(1_000), "999+")
        let sortWidth = max(LibraryCategoryMetrics.width(title: LibrarySort.activity.title, count: 0) + 28, 168)
        let total = large.reduce(CGFloat.zero, +) + CGFloat(filters.count - 1) * 10 + 10 + sortWidth
        XCTAssertLessThanOrEqual(total, 1_632, "Seven chips plus sort still fit the 1920pt content width")
    }

    func testPerCategoryFocusIgnoresRemovedWorks() throws {
        let app = fixtureModel()
        defer { app.contentStore.clear() }
        app.libraryFilter = .watching
        let entries = app.libraryEntries()
        let first = try XCTUnwrap(entries.first).cardFocusID
        app.libraryCategoryFocus[.watching] = first
        XCTAssertEqual(app.libraryRememberedFocus(in: entries), first)
        app.libraryCategoryFocus[.watching] = "library-demo-missing"
        XCTAssertNil(app.libraryRememberedFocus(in: entries),
                     "A removed work must fall back to the first card, not a stale identity")
    }

    func testCalendarDayKeysAreStableLocalDates() {
        var components = DateComponents()
        components.year = 2026; components.month = 11; components.day = 11
        let date = Calendar.current.date(from: components)!
        XCTAssertEqual(CalendarView.dayKey(date), "2026-11-11")
        XCTAssertEqual(CalendarView.dayKey(date), CalendarView.dayKey(date.addingTimeInterval(3_600)))
    }
}
