import Foundation
import Testing
@testable import DokiCore

@Suite("Continue watching presentation")
struct ContinueWatchingPresentationTests {
    private func makeItem(position: Double, duration: Double) -> ContinueWatchingItem {
        let library = DemoLibrary()
        let subject = library.subjects[0]
        let episode = library.episodes(for: subject)[0]
        return ContinueWatchingItem(
            subject: subject,
            episode: episode,
            positionSeconds: position,
            durationSeconds: duration,
            updatedAt: .now
        )
    }

    @Test("Recorded duration drives fraction and remaining text")
    func recordedDurationWins() {
        let item = makeItem(position: 600, duration: 1_440)
        #expect(abs(item.fraction - 600.0 / 1_440.0) < 0.0001)
        #expect(item.remainingText == "剩 14 分钟")
    }

    @Test("Unknown duration falls back to watched time instead of a fake 0%")
    func unknownDurationFallback() {
        let item = makeItem(position: 120, duration: 0)
        #expect(item.fraction == 0)
        #expect(item.remainingText == "已看 2 分钟")
        #expect(item.accessibilityProgressValue == "已看 2 分钟")
    }

    @Test("Tail and overrun use the less-than-one-minute state")
    func tailState() {
        #expect(makeItem(position: 1_400, duration: 1_440).remainingText == "剩不到 1 分钟")
        #expect(makeItem(position: 1_500, duration: 1_440).remainingText == "剩不到 1 分钟")
    }

    @Test("Sub-minute meaningful progress shows watched seconds instead of full episode duration")
    func subMinuteProgressAvoidsFullDurationCopy() {
        #expect(makeItem(position: 0, duration: 1_440).remainingText == nil)
        #expect(makeItem(position: 30, duration: 1_440).remainingText == "已看 30 秒")
        #expect(makeItem(position: 45, duration: 1_440).remainingText == "已看 45 秒")
        #expect(makeItem(position: 90, duration: 1_440).remainingText == "剩 23 分钟")
    }

    @Test("Episode line trims an empty title")
    func episodeLine() {
        #expect(
            ContinueWatchingItem.episodeLine(number: 2, title: "  学生会也有洞！ ")
                == "第 2 话 · 学生会也有洞！"
        )
        #expect(ContinueWatchingItem.episodeLine(number: 3, title: "   ") == "第 3 话")
    }

    @Test("Meaningful resume threshold filters brief accidental taps across clip lengths")
    func meaningfulResumeThreshold() {
        // 24-minute TV episode: requires 30s
        #expect(!PlaybackProgressPolicy.isMeaningfulResume(position: 0, duration: 1_440))
        #expect(!PlaybackProgressPolicy.isMeaningfulResume(position: 2, duration: 1_440))
        #expect(!PlaybackProgressPolicy.isMeaningfulResume(position: 29, duration: 1_440))
        #expect(PlaybackProgressPolicy.isMeaningfulResume(position: 30, duration: 1_440))
        // 3-minute short anime: requires 5% = 9s
        #expect(!PlaybackProgressPolicy.isMeaningfulResume(position: 8, duration: 180))
        #expect(PlaybackProgressPolicy.isMeaningfulResume(position: 9, duration: 180))
        // Unknown duration falls back to 30s
        #expect(!PlaybackProgressPolicy.isMeaningfulResume(position: 10, duration: 0))
        #expect(PlaybackProgressPolicy.isMeaningfulResume(position: 30, duration: 0))
    }

    @Test("Continuity completion advances at ED across shorts, TV, and 2h movies")
    func continuityCompletionAcrossDurations() {
        // 24m TV (1440s): 90% = 1296s (2m24s left)
        #expect(!PlaybackProgressPolicy.isCompletedForContinuity(position: 1_260, duration: 1_440))
        #expect(PlaybackProgressPolicy.isCompletedForContinuity(position: 1_320, duration: 1_440))
        // 3m short (180s): 90% = 162s
        #expect(!PlaybackProgressPolicy.isCompletedForContinuity(position: 150, duration: 180))
        #expect(PlaybackProgressPolicy.isCompletedForContinuity(position: 162, duration: 180))
        // 2h movie (7200s): max(90%, duration - 180) = 7020s (3m left)
        #expect(!PlaybackProgressPolicy.isCompletedForContinuity(position: 6_600, duration: 7_200))
        #expect(PlaybackProgressPolicy.isCompletedForContinuity(position: 7_050, duration: 7_200))
    }

    @Test("Status badges, progress bar visibility, and play titles distinguish card modes")
    func presentationModes() {
        let library = DemoLibrary()
        let subject = library.subjects[0]
        let episode = library.episodes(for: subject)[0]

        let resuming = ContinueWatchingItem(
            subject: subject, episode: episode,
            positionSeconds: 300, durationSeconds: 1_440, updatedAt: .now
        )
        #expect(resuming.showsProgressBar)
        #expect(resuming.statusBadge == nil)
        #expect(resuming.playTitle == "继续播放")

        let next = ContinueWatchingItem(
            subject: subject, episode: episode,
            positionSeconds: 0, durationSeconds: 1_440, updatedAt: .now,
            isNextEpisode: true
        )
        #expect(!next.showsProgressBar)
        #expect(next.statusBadge == "下一集")
        #expect(next.remainingText == nil)
        #expect(next.playTitle == "播放下一集")

        let newEp = ContinueWatchingItem(
            subject: subject, episode: episode,
            positionSeconds: 0, durationSeconds: 1_440, updatedAt: .now,
            isNextEpisode: true, isNewEpisode: true
        )
        #expect(!newEp.showsProgressBar)
        #expect(newEp.statusBadge == "新剧集")
        #expect(newEp.episodeLine.hasPrefix("新剧集 · "))

        let rewatchMid = ContinueWatchingItem(
            subject: subject, episode: episode,
            positionSeconds: 300, durationSeconds: 1_440, updatedAt: .now,
            isNextEpisode: false, isRewatch: true
        )
        #expect(rewatchMid.showsProgressBar)
        #expect(rewatchMid.statusBadge == "重温")
        #expect(rewatchMid.playTitle == "继续重温")

        let rewatchNext = ContinueWatchingItem(
            subject: subject, episode: episode,
            positionSeconds: 0, durationSeconds: 1_440, updatedAt: .now,
            isNextEpisode: true, isRewatch: true
        )
        #expect(!rewatchNext.showsProgressBar)
        #expect(rewatchNext.statusBadge == "重温 · 下一集")
        #expect(rewatchNext.playTitle == "继续重温")
    }
}
