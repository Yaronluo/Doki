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
}
