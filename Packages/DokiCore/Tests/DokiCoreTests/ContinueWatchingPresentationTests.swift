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

    @Test("Episode line trims an empty title")
    func episodeLine() {
        #expect(
            ContinueWatchingItem.episodeLine(number: 2, title: "  学生会也有洞！ ")
                == "第 2 话 · 学生会也有洞！"
        )
        #expect(ContinueWatchingItem.episodeLine(number: 3, title: "   ") == "第 3 话")
    }
}
