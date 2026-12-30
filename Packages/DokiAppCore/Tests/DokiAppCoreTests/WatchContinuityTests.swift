import Foundation
import Testing
import DokiCore
import DokiPlayback
@testable import DokiAppCore

@MainActor
@Suite("Watch continuity")
struct WatchContinuityTests {
    private func withSubject(_ test: (AppModel, Subject, [Episode]) throws -> Void) throws {
        let suite = "com.doki.watch-continuity.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = false
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":73421,"type":2,"name":"Series","eps":3}"#.utf8)).subject()
        let chapters = [
            CatalogEpisode(id: 501, sort: 1, airdate: "2025-01-01", duration: "24:00"),
            CatalogEpisode(id: 502, sort: 2, airdate: "2025-01-08", duration: "24:00"),
            CatalogEpisode(id: 503, sort: 3, airdate: "2025-01-15", duration: "24:00")
        ].map { $0.episode(subjectID: subject.id) }
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = chapters
        try test(model, subject, chapters)
    }

    private func entry(_ episode: Episode, at seconds: Double, age: TimeInterval = 0) -> PlaybackPosition {
        PlaybackPosition(subjectID: episode.subjectID, episodeID: episode.id, positionSeconds: seconds,
                         durationSeconds: 1440, updatedAt: .now.addingTimeInterval(-age), sourceID: "old")
    }

    @Test func completingAnEpisodePromotesOnlyItsNextAiredEpisode() throws {
        try withSubject { model, subject, chapters in
            model.progress = ProgressBook([entry(chapters[0], at: 400, age: 60), entry(chapters[1], at: 1440)])
            let next = try #require(model.continueWatching.first)
            #expect(next.episode.id == chapters[2].id)
            #expect(next.isNextEpisode)
            #expect(next.positionSeconds == 0)
            #expect(next.remainingText == nil)
            #expect(model.subjectWatchAction(for: subject) == .play(chapters[2]))

            model.hideFromContinueWatching(next)
            #expect(model.continueWatching.isEmpty)
            #expect(model.progress.position(for: chapters[0].id)?.positionSeconds == 400)
            #expect(model.progress.position(for: chapters[1].id)?.positionSeconds == 1440)
        }
    }

    @Test func aFutureEpisodeAndOlderIncompleteHistoryDoNotBecomeThePrimaryAction() throws {
        try withSubject { model, subject, chapters in
            let upcoming = CatalogEpisode(id: 503, sort: 3, airdate: "2099-01-01").episode(subjectID: subject.id)
            model.catalogEpisodes[subject.id] = [chapters[0], chapters[1], upcoming]
            model.progress = ProgressBook([entry(chapters[0], at: 400, age: 60), entry(chapters[1], at: 1440)])
            #expect(model.continueWatching.isEmpty)
            #expect(model.subjectWatchAction(for: subject) == .upcoming(upcoming.airDate))
        }
    }

    @Test func explicitUnwatchedRemainsTheDetailTargetAndFinishedSeasonOffersRewatch() throws {
        try withSubject { model, subject, chapters in
            model.progress = ProgressBook([entry(chapters[0], at: 1440, age: 120),
                                           entry(chapters[1], at: 1440, age: 60), entry(chapters[2], at: 1440)])
            #expect(model.subjectWatchAction(for: subject) == .completed)
            model.manualWatchOverrides[chapters[1].id] = false
            #expect(model.subjectWatchAction(for: subject) == .play(chapters[1]))
        }
    }

    @Test func playbackRecoveryUsesTheFailureStage() {
        #expect(PlaybackRecoveryAction(failure: .init(stage: .expiredAsset, message: "", retryable: true), hasAlternateSources: true) == .reconnect)
        #expect(PlaybackRecoveryAction(failure: .init(stage: .wrongEpisode, message: "", retryable: true), hasAlternateSources: true) == .confirmEpisode)
        #expect(PlaybackRecoveryAction(failure: .init(stage: .firstFrame, message: "", retryable: true), hasAlternateSources: true) == .switchSource)
        #expect(PlaybackRecoveryAction(failure: .init(stage: .firstFrame, message: "", retryable: true), hasAlternateSources: false) == .retry)
    }

    @Test func briefAccidentalTapDoesNotPolluteContinueWatchingOrOverridePriorProgress() throws {
        try withSubject { model, _, chapters in
            // 1. Opening a fresh show for 5 seconds must not enter Continue Watching.
            model.progress = ProgressBook([entry(chapters[0], at: 5)])
            #expect(model.continueWatching.isEmpty)

            // 2. Finishing Ep 1 then auto-playing 3s of Ep 2 promotes "下一集 · 第 2 话"
            // instead of showing Ep 2 with an empty bar and "剩 24 分钟".
            model.progress = ProgressBook([
                entry(chapters[0], at: 1440, age: 60),
                entry(chapters[1], at: 3, age: 0),
            ])
            let promoted = try #require(model.continueWatching.first)
            #expect(promoted.episode.id == chapters[1].id)
            #expect(promoted.isNextEpisode)
            #expect(!promoted.showsProgressBar)
            #expect(promoted.remainingText == nil)

            // 3. Resuming Ep 2 (10:00) then briefly tapping Ep 1 (5s) preserves Ep 2.
            model.progress = ProgressBook([
                entry(chapters[1], at: 600, age: 120),
                entry(chapters[0], at: 5, age: 0),
            ])
            let preserved = try #require(model.continueWatching.first)
            #expect(preserved.episode.id == chapters[1].id)
            #expect(!preserved.isNextEpisode)
            #expect(preserved.positionSeconds == 600)
        }
    }

    @Test func stoppingDuringEndingCreditsAdvancesToNextEpisode() throws {
        try withSubject { model, _, chapters in
            // Stopping at 22:00 / 24:00 (2 min left, inside ED) promotes Ep 2.
            model.progress = ProgressBook([entry(chapters[0], at: 1320)])
            let next = try #require(model.continueWatching.first)
            #expect(next.episode.id == chapters[1].id)
            #expect(next.isNextEpisode)
            #expect(next.statusBadge == "下一集")
            #expect(!next.showsProgressBar)
        }
    }

    @Test func completedDroppedAndPausedExitImmediatelyUnlessActivelyRewatched() throws {
        try withSubject { model, subject, chapters in
            let past = Date.now.addingTimeInterval(-3600)
            model.progress = ProgressBook([
                PlaybackPosition(subjectID: subject.id, episodeID: chapters[0].id,
                                 positionSeconds: 400, durationSeconds: 1440, updatedAt: past)
            ])
            #expect(model.continueWatching.count == 1)

            // Marking dropped/paused/completed after playback removes it immediately.
            model.setFollowState(subject, state: .dropped)
            #expect(model.continueWatching.isEmpty)

            model.setFollowState(subject, state: .paused)
            #expect(model.continueWatching.isEmpty)

            model.setFollowState(subject, state: .completed)
            #expect(model.continueWatching.isEmpty)
        }
    }

    @Test func rewatchingCompletedShowWithRemoteWatchedEpisodesStaysAndAdvances() throws {
        try withSubject { model, subject, chapters in
            let monthsAgo = Date.now.addingTimeInterval(-90 * 86_400)
            model.accountCollectionTypes[subject.id] = 2 // completed
            model.accountCollectionUpdatedAt[subject.id] = monthsAgo
            for ep in chapters {
                model.remoteEpisodeStates[ep.id] = true
            }

            // Brief 5-second accidental tap on a completed show must NOT start rewatch.
            model.progress = ProgressBook([entry(chapters[0], at: 5)])
            #expect(model.continueWatching.isEmpty)

            // Watching Ep 1 for 5 minutes enters Rewatch mode and aligns detail action.
            model.progress = ProgressBook([entry(chapters[0], at: 300)])
            let midRewatch = try #require(model.continueWatching.first)
            #expect(midRewatch.episode.id == chapters[0].id)
            #expect(midRewatch.isRewatch)
            #expect(!midRewatch.isNextEpisode)
            #expect(midRewatch.showsProgressBar)
            #expect(midRewatch.statusBadge == "重温")
            #expect(model.subjectWatchAction(for: subject) == .resume(chapters[0], seconds: 300))

            // Finishing Ep 1 promotes Ep 2 even though Bangumi has Ep 2 marked watched.
            model.progress = ProgressBook([entry(chapters[0], at: 1360)])
            let nextRewatch = try #require(model.continueWatching.first)
            #expect(nextRewatch.episode.id == chapters[1].id)
            #expect(nextRewatch.isRewatch)
            #expect(nextRewatch.isNextEpisode)
            #expect(nextRewatch.statusBadge == "重温 · 下一集")
            #expect(!nextRewatch.showsProgressBar)
            #expect(model.subjectWatchAction(for: subject) == .play(chapters[1]))

            // Finishing the final episode ends the rewatch cleanly.
            model.progress = ProgressBook([entry(chapters[2], at: 1400)])
            #expect(model.continueWatching.isEmpty)
            #expect(model.subjectWatchAction(for: subject) == .completed)
        }
    }

    @Test func newlyAiredSimulcastEpisodeFloatsToTopWithNewBadge() throws {
        try withSubject { model, subjectA, chaptersA in
            let subjectB = try JSONDecoder().decode(
                CatalogSubject.self, from: Data(#"{"id":88888,"type":2,"name":"Other","eps":3}"#.utf8)
            ).subject()
            let chaptersB = [
                CatalogEpisode(id: 601, sort: 1, airdate: "2025-01-01", duration: "24:00"),
                CatalogEpisode(id: 602, sort: 2, airdate: "2025-01-08", duration: "24:00"),
            ].map { $0.episode(subjectID: subjectB.id) }
            model.catalogSubjects[subjectB.id] = subjectB
            model.catalogEpisodes[subjectB.id] = chaptersB

            let yesterday = Date.now.addingTimeInterval(-86_400)
            let formatter = DateFormatter()
            formatter.calendar = DiscoveryPolicy.calendar
            formatter.timeZone = DiscoveryPolicy.calendar.timeZone
            formatter.dateFormat = "yyyy-MM-dd"
            let yesterdayStr = formatter.string(from: yesterday)

            let airedEp2 = CatalogEpisode(id: 502, sort: 2, airdate: yesterdayStr, duration: "24:00")
                .episode(subjectID: subjectA.id)
            model.catalogEpisodes[subjectA.id] = [chaptersA[0], airedEp2]

            // Subject A Ep 1 finished 5 days ago; Subject B Ep 1 paused 3 days ago.
            // Because Subject A Ep 2 aired yesterday (> 5 days ago), A floats ahead of B!
            model.progress = ProgressBook([
                entry(chaptersA[0], at: 1440, age: 5 * 86_400),
                entry(chaptersB[0], at: 500, age: 3 * 86_400),
            ])
            let items = model.continueWatching
            #expect(items.count == 2)
            #expect(items[0].subject.id == subjectA.id)
            #expect(items[0].episode.id == airedEp2.id)
            #expect(items[0].isNextEpisode)
            #expect(items[0].isNewEpisode)
            #expect(items[0].statusBadge == "新剧集")
            #expect(items[1].subject.id == subjectB.id)
        }
    }

    @Test func coldStartFallsBackToLocalCatalogDBForNextEpisodePromotion() throws {
        try withSubject { model, _, chapters in
            model.progress = ProgressBook([entry(chapters[0], at: 1440)])
            model.persistCatalog()
            model.catalogDB.flush()
            model.catalogEpisodes = [:] // Simulate cold start before RAM episode load

            let next = try #require(model.continueWatching.first)
            #expect(next.episode.id == chapters[1].id)
            #expect(next.isNextEpisode)
        }
    }

    @Test func markingCurrentOrNextEpisodeWatchedAdvancesImmediately() throws {
        try withSubject { model, _, chapters in
            model.progress = ProgressBook([entry(chapters[0], at: 400)])
            #expect(model.continueWatching.first?.episode.id == chapters[0].id)

            // Mark Ep 1 watched -> promotes Ep 2
            model.markWatched(chapters[0], watched: true)
            let ep2 = try #require(model.continueWatching.first)
            #expect(ep2.episode.id == chapters[1].id)
            #expect(ep2.isNextEpisode)

            // Mark promoted Ep 2 watched -> promotes Ep 3
            model.markWatched(chapters[1], watched: true)
            let ep3 = try #require(model.continueWatching.first)
            #expect(ep3.episode.id == chapters[2].id)
            #expect(ep3.isNextEpisode)
        }
    }

    @Test func remoteBangumiWatchedNewerThanLocalPauseAdvancesToNextEpisode() throws {
        try withSubject { model, subject, chapters in
            let yesterday = Date.now.addingTimeInterval(-86_400)
            model.progress = ProgressBook([
                PlaybackPosition(subjectID: subject.id, episodeID: chapters[0].id,
                                 positionSeconds: 500, durationSeconds: 1440, updatedAt: yesterday)
            ])
            model.accountCollectionTypes[subject.id] = 3 // watching
            model.accountCollectionUpdatedAt[subject.id] = Date.now
            model.remoteEpisodeStates[chapters[0].id] = true

            let next = try #require(model.continueWatching.first)
            #expect(next.episode.id == chapters[1].id)
            #expect(next.isNextEpisode)
            #expect(!next.isRewatch)
        }
    }

    @Test func overallCompletedShowWithoutPerEpisodeMarksStaysCompletedAndSkipsBangumiAutoWriteOnRewatch() throws {
        try withSubject { model, subject, chapters in
            // Stale mid-episode progress from before the user marked the overall show completed
            // (with NO per-episode watched marks on Bangumi).
            let past = Date.now.addingTimeInterval(-7200)
            model.progress = ProgressBook([
                PlaybackPosition(subjectID: subject.id, episodeID: chapters[0].id,
                                 positionSeconds: 400, durationSeconds: 1440, updatedAt: past)
            ])
            model.accountCollectionTypes[subject.id] = 2 // completed
            model.accountCollectionUpdatedAt[subject.id] = Date.now.addingTimeInterval(-3600)

            // Neither Continue Watching nor the Detail primary button surfaces stale pre-completion progress.
            #expect(model.continueWatching.isEmpty)
            #expect(model.subjectWatchAction(for: subject) == .completed)

            // Now start rewatching Ep 1 and cross the auto-watch threshold:
            // must NOT enqueue a Bangumi per-episode write (which would bump collection updated_at)
            // and must cleanly advance to "重温 · 下一集" (Ep 2).
            let route = PlaybackRoute(subject: subject, episode: chapters[0], sourceID: "src", startAtSeconds: 0)
            model.playerRoute = route
            model.activatePlaybackRoute(route)
            model.recordPlayback(route: route, position: 1380, duration: 1440, reason: .watched)

            #expect(model.syncQueue.items.isEmpty)
            #expect(model.manualWatchOverrides[chapters[0].id] == nil)
            let next = try #require(model.continueWatching.first)
            #expect(next.episode.id == chapters[1].id)
            #expect(next.isRewatch)
            #expect(next.isNextEpisode)
            #expect(model.subjectWatchAction(for: subject) == .play(chapters[1]))
        }
    }

    @Test func thirdWatchAdvancesCleanlyThroughPreviouslyRewatchedEpisodes() throws {
        try withSubject { model, subject, chapters in
            let sixMonthsAgo = Date.now.addingTimeInterval(-180 * 86_400)
            let lastMonth = Date.now.addingTimeInterval(-30 * 86_400)
            model.accountCollectionTypes[subject.id] = 2 // completed
            model.collectionStateChangedAt[subject.id] = sixMonthsAgo
            model.accountCollectionUpdatedAt[subject.id] = sixMonthsAgo

            // 2nd watch finished all 3 episodes last month (> sixMonthsAgo).
            // Today (3rd watch), user finishes Ep 1 again -> must still promote Ep 2!
            model.progress = ProgressBook([
                PlaybackPosition(subjectID: subject.id, episodeID: chapters[0].id,
                                 positionSeconds: 1380, durationSeconds: 1440, updatedAt: Date.now),
                PlaybackPosition(subjectID: subject.id, episodeID: chapters[1].id,
                                 positionSeconds: 1440, durationSeconds: 1440, updatedAt: lastMonth),
                PlaybackPosition(subjectID: subject.id, episodeID: chapters[2].id,
                                 positionSeconds: 1440, durationSeconds: 1440, updatedAt: lastMonth),
            ])
            let ep2 = try #require(model.continueWatching.first)
            #expect(ep2.episode.id == chapters[1].id)
            #expect(ep2.isRewatch)
            #expect(ep2.isNextEpisode)
            #expect(model.subjectWatchAction(for: subject) == .play(chapters[1]))
        }
    }

    @Test func ratingOrCommentRefreshOnCompletedShowDoesNotInterruptActiveRewatch() throws {
        try withSubject { model, subject, chapters in
            let sixMonthsAgo = Date.now.addingTimeInterval(-180 * 86_400)
            let tenMinutesAgo = Date.now.addingTimeInterval(-600)
            model.accountCollectionTypes[subject.id] = 2 // completed
            model.collectionStateChangedAt[subject.id] = sixMonthsAgo
            // User edited rating/comment on Bangumi 1 minute ago (same status = completed),
            // which refreshed `accountCollectionUpdatedAt` newer than the rewatch checkpoint.
            model.accountCollectionUpdatedAt[subject.id] = Date.now.addingTimeInterval(-60)

            model.progress = ProgressBook([
                PlaybackPosition(subjectID: subject.id, episodeID: chapters[0].id,
                                 positionSeconds: 420, durationSeconds: 1440, updatedAt: tenMinutesAgo)
            ])
            let item = try #require(model.continueWatching.first)
            #expect(item.episode.id == chapters[0].id)
            #expect(item.isRewatch)
            #expect(item.positionSeconds == 420)
        }
    }

    @Test func manuallyUnwatchedFinishedEpisodeHidesRemainingDurationCopy() throws {
        try withSubject { model, _, chapters in
            model.progress = ProgressBook([entry(chapters[0], at: 1440)])
            model.manualWatchOverrides[chapters[0].id] = false
            let item = try #require(model.continueWatching.first)
            #expect(item.episode.id == chapters[0].id)
            #expect(item.positionSeconds == 0)
            #expect(!item.showsProgressBar)
            #expect(item.remainingText == nil)
        }
    }

    @Test func rewatchingEarlierEpisodePreservesMidEpisodeCheckpointOnLaterEpisode() throws {
        try withSubject { model, subject, chapters in
            // Watching show: Ep 1 watched, Ep 2 watched, Ep 3 paused mid-way at 12:00 (720s).
            // User then rewatches Ep 1 to completion -> returns to Ep 3 at 12:00 (not 00:00!).
            model.accountCollectionTypes[subject.id] = 3 // watching
            model.remoteEpisodeStates[chapters[1].id] = true
            model.progress = ProgressBook([
                entry(chapters[2], at: 720, age: 3600),
                entry(chapters[0], at: 1440, age: 0),
            ])
            let item = try #require(model.continueWatching.first)
            #expect(item.episode.id == chapters[2].id)
            #expect(!item.isNextEpisode)
            #expect(item.positionSeconds == 720)
            #expect(item.showsProgressBar)
            #expect(item.remainingText == "剩 12 分钟")
        }
    }
}
