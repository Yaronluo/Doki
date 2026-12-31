import Foundation
import Testing
import DokiCore
@testable import DokiAppCore

@MainActor
@Suite("Library activity sort", .serialized)
struct LibrarySortTests {
    private static func makeIsolatedDefaults() -> (suiteName: String, defaults: UserDefaults) {
        let suiteName = "com.doki.library-sort.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (suiteName, defaults)
    }

    private static func makeModel(defaults: UserDefaults) -> AppModel {
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = false
        return model
    }

    private func makeSubject(id: Int, title: String) throws -> Subject {
        let payload = #"{"id":\#(id),"type":2,"name":"\#(title)","name_cn":"\#(title)","platform":"TV"}"#
        return try JSONDecoder().decode(CatalogSubject.self, from: Data(payload.utf8)).subject()
    }

    private func makeEpisode(id: String, subjectID: String, number: Int) -> Episode {
        Episode(
            id: id,
            bgmEpisodeId: number,
            subjectID: subjectID,
            number: number,
            sort: Double(number),
            title: "第 \(number) 话",
            synopsis: "",
            durationSeconds: 1_440,
            airDate: nil,
            availability: .available
        )
    }

    @Test func activitySortAppliesAcrossCompletedAndPlannedCategories() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = Self.makeModel(defaults: defaults)

        let alpha = try makeSubject(id: 1001, title: "Alpha")
        let beta = try makeSubject(id: 1002, title: "Beta")
        let gamma = try makeSubject(id: 1003, title: "Gamma")
        for subject in [alpha, beta, gamma] {
            model.catalogSubjects[subject.id] = subject
        }
        let base = Date(timeIntervalSince1970: 1_800_000_000)

        // 已看: explicit sort must use collection updates instead of forcing title order.
        for subject in [alpha, beta, gamma] { model.followOverrides[subject.id] = .completed }
        model.applyFollowOverrides()
        model.accountCollectionUpdatedAt[gamma.id] = base.addingTimeInterval(-60)
        model.accountCollectionUpdatedAt[beta.id] = base
        model.accountCollectionUpdatedAt[alpha.id] = base.addingTimeInterval(-120)

        model.libraryFilter = .completed
        model.librarySort = .title
        #expect(model.libraryEntries().map(\.id) == [alpha.id, beta.id, gamma.id])
        model.librarySort = .activity
        #expect(model.libraryEntries().map(\.id) == [beta.id, gamma.id, alpha.id])

        // 想看: same rule applies when the user explicitly chooses 最近活动.
        for subject in [alpha, beta, gamma] { model.followOverrides[subject.id] = .planned }
        model.applyFollowOverrides()
        model.accountCollectionUpdatedAt[alpha.id] = base.addingTimeInterval(120)
        model.accountCollectionUpdatedAt[gamma.id] = base
        model.accountCollectionUpdatedAt[beta.id] = base.addingTimeInterval(-120)

        model.libraryFilter = .planned
        model.librarySort = .title
        #expect(model.libraryEntries().map(\.id) == [alpha.id, beta.id, gamma.id])
        model.librarySort = .activity
        #expect(model.libraryEntries().map(\.id) == [alpha.id, gamma.id, beta.id])
    }

    @Test func activitySortUsesNewestOfPlaybackCollectionAndLocalChange() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = Self.makeModel(defaults: defaults)

        let played = try makeSubject(id: 2001, title: "Alpha")
        let collected = try makeSubject(id: 2002, title: "Beta")
        let followed = try makeSubject(id: 2003, title: "Gamma")
        let untouched = try makeSubject(id: 2004, title: "Delta")
        for subject in [played, collected, followed, untouched] {
            model.catalogSubjects[subject.id] = subject
            model.followOverrides[subject.id] = .watching
        }
        model.applyFollowOverrides()

        let base = Date(timeIntervalSince1970: 1_800_000_000)
        model.progress.record(
            subjectID: played.id,
            episodeID: "bgm-ep-2001-1",
            positionSeconds: 120,
            durationSeconds: 1_440,
            at: base.addingTimeInterval(-300)
        )
        model.accountCollectionUpdatedAt[collected.id] = base.addingTimeInterval(-200)
        model.followChangedAt[followed.id] = base.addingTimeInterval(-100)

        model.libraryFilter = .watching
        model.librarySort = .activity
        #expect(model.libraryEntries().map(\.id) == [followed.id, collected.id, played.id, untouched.id])

        // Newer Bangumi update overrides an older local playback checkpoint.
        model.accountCollectionUpdatedAt[played.id] = base.addingTimeInterval(-50)
        #expect(model.libraryEntries().map(\.id) == [played.id, followed.id, collected.id, untouched.id])
    }

    @Test func activitySortPrefersTodayThenTitleAndIgnoresCategoryFallback() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = Self.makeModel(defaults: defaults)

        let alpha = try makeSubject(id: 3001, title: "Alpha")
        let beta = try makeSubject(id: 3002, title: "Beta")
        let gamma = try makeSubject(id: 3003, title: "Gamma")
        for subject in [alpha, beta, gamma] {
            model.catalogSubjects[subject.id] = subject
            model.followOverrides[subject.id] = .planned
        }
        let weekday = Calendar.current.component(.weekday, from: .now)
        model.catalogDays[weekday] = [beta.id]

        model.libraryFilter = .planned
        model.librarySort = .title
        #expect(model.libraryEntries().map(\.id) == [alpha.id, beta.id, gamma.id])
        model.librarySort = .activity
        #expect(model.libraryEntries().map(\.id) == [beta.id, alpha.id, gamma.id])

        // 今日放送 previously ignored activity and stayed alphabetical; now it
        // should honor the newest collection update while keeping title ties.
        model.followOverrides[gamma.id] = .watching
        model.followOverrides[beta.id] = .watching
        model.applyFollowOverrides()
        model.catalogDays[weekday] = [beta.id, gamma.id]
        model.accountCollectionUpdatedAt[gamma.id] = Date(timeIntervalSince1970: 1_800_000_120)
        model.accountCollectionUpdatedAt[beta.id] = Date(timeIntervalSince1970: 1_800_000_000)
        model.libraryFilter = .today
        model.librarySort = .title
        #expect(model.libraryEntries().map(\.id) == [beta.id, gamma.id])
        model.librarySort = .activity
        #expect(model.libraryEntries().map(\.id) == [gamma.id, beta.id])
    }

    @Test func localFollowAndWatchActionsRecordActivityAndPersist() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = Self.makeModel(defaults: defaults)

        let alpha = try makeSubject(id: 4001, title: "Alpha")
        let beta = try makeSubject(id: 4002, title: "Beta")
        for subject in [alpha, beta] {
            model.catalogSubjects[subject.id] = subject
            model.followOverrides[subject.id] = .completed
        }
        model.applyFollowOverrides()
        model.libraryFilter = .completed
        model.librarySort = .activity
        #expect(model.libraryEntries().map(\.id) == [alpha.id, beta.id])

        model.setFollowState(beta, state: .completed)
        #expect(model.followChangedAt[beta.id] != nil)
        #expect(model.libraryEntries().map(\.id) == [beta.id, alpha.id])

        let episode = makeEpisode(id: "bgm-ep-1", subjectID: alpha.id, number: 1)
        model.catalogEpisodes[alpha.id] = [episode]
        model.markWatched(episode, watched: true)
        #expect(model.followChangedAt[alpha.id] != nil)

        let reloaded = Self.makeModel(defaults: defaults)
        #expect(reloaded.followChangedAt[beta.id] != nil)
        #expect(reloaded.followChangedAt[alpha.id] != nil)
    }

    @Test func pausedAndDroppedRemainSeparateFiltersCountsAndStatusLines() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = Self.makeModel(defaults: defaults)

        let watching = try makeSubject(id: 5001, title: "Watching")
        let planned = try makeSubject(id: 5002, title: "Planned")
        let completed = try makeSubject(id: 5003, title: "Completed")
        let paused = try makeSubject(id: 5004, title: "Paused")
        let dropped = try makeSubject(id: 5005, title: "Dropped")
        let states: [(Subject, Subject.FollowState)] = [
            (watching, .watching), (planned, .planned), (completed, .completed),
            (paused, .paused), (dropped, .dropped),
        ]
        for (subject, state) in states {
            model.catalogSubjects[subject.id] = subject
            model.followOverrides[subject.id] = state
        }
        model.applyFollowOverrides()

        #expect(model.libraryCounts[.all] == 5)
        #expect(model.libraryCounts[.paused] == 1)
        #expect(model.libraryCounts[.dropped] == 1)
        #expect(model.filteredSubjects(for: .paused).map(\.id) == [paused.id])
        #expect(model.filteredSubjects(for: .dropped).map(\.id) == [dropped.id])
        #expect(model.libraryEntries(filter: .paused).map(\.id) == [paused.id])
        #expect(model.libraryEntries(filter: .dropped).map(\.id) == [dropped.id])

        // Status lines must never relabel a dropped work as paused or vice versa.
        let pausedEntry = try #require(model.libraryEntries(filter: .paused).first)
        let droppedEntry = try #require(model.libraryEntries(filter: .dropped).first)
        #expect(pausedEntry.statusLine == "已搁置")
        #expect(droppedEntry.statusLine == "已抛弃")
        #expect(pausedEntry.follow.title == "已搁置")
        #expect(droppedEntry.follow.title == "已抛弃")

        // Watched counts and resume checkpoints keep each state's own label.
        let pausedWatched = LibraryEntry(
            subject: paused, follow: .paused, latest: nil, activityAt: .distantPast,
            resumeEpisode: nil, nextEpisode: nil, totalEpisodes: 12, watchedCount: 4, isToday: false
        )
        let droppedWatched = LibraryEntry(
            subject: dropped, follow: .dropped, latest: nil, activityAt: .distantPast,
            resumeEpisode: nil, nextEpisode: nil, totalEpisodes: 12, watchedCount: 4, isToday: false
        )
        #expect(pausedWatched.statusLine == "搁置 · 已看 4 / 12 话")
        #expect(droppedWatched.statusLine == "已抛弃 · 已看 4 / 12 话")

        let episode = makeEpisode(id: "bgm-ep-5004-1", subjectID: paused.id, number: 3)
        let latest = PlaybackPosition(
            subjectID: paused.id, episodeID: episode.id, positionSeconds: 320,
            durationSeconds: 1_440, updatedAt: .now, sourceID: "test"
        )
        let pausedResume = LibraryEntry(
            subject: paused, follow: .paused, latest: latest, activityAt: .now,
            resumeEpisode: episode, nextEpisode: nil, totalEpisodes: 12, watchedCount: 2, isToday: false
        )
        let droppedResume = LibraryEntry(
            subject: dropped, follow: .dropped, latest: latest, activityAt: .now,
            resumeEpisode: episode, nextEpisode: nil, totalEpisodes: 12, watchedCount: 2, isToday: false
        )
        #expect(pausedResume.statusLine == "搁置 · 看到第 3 话")
        #expect(droppedResume.statusLine == "已抛弃 · 看到第 3 话")

        // The library filter order and titles keep 搁置 / 抛弃 as distinct categories.
        #expect(LibraryFilter.allCases.map(\.title) == ["全部", "在看", "今日放送", "想看", "已看", "搁置", "抛弃"])
        #expect(LibraryFocus.filterID(.paused) != LibraryFocus.filterID(.dropped))
    }
}
