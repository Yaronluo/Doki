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
}
