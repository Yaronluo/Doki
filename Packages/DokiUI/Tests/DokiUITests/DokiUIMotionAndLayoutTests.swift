import CoreGraphics
import Foundation
import Testing
import DokiCore
@testable import DokiUI

@Suite("DokiUI motion math and shared invariants")
struct DokiUIMotionAndLayoutTests {
    @Test("Studio showcase Ken Burns stays inside gap-free scale and translation bounds")
    func studioShowcaseMotionBounds() {
        let styles: [DokiStudioCinemaBackdrop.LayoutStyle] = [
            .portraitBrandMist,
            .wideRightCinema,
            .tvFullBleedCinema,
        ]
        for style in styles {
            let maxX: CGFloat = style == .portraitBrandMist ? 11 : 16
            let maxY: CGFloat = style == .portraitBrandMist ? 5 : 6
            for slideIndex in 0..<6 {
                for step in 0...10 {
                    let elapsed = (DokiStudioShowcaseMotion.slideDuration * Double(step)) / 10.0
                    let transform = DokiStudioShowcaseMotion.frameTransform(
                        elapsedInSlide: elapsed,
                        slideIndex: slideIndex,
                        style: style
                    )
                    #expect(transform.scale >= 1.08 - 0.0001)
                    #expect(transform.scale <= 1.14 + 0.0001)
                    #expect(abs(transform.offsetX) <= maxX + 0.0001)
                    #expect(abs(transform.offsetY) <= maxY + 0.0001)
                }
            }
        }
        // Even slides zoom in (1.08 -> 1.14), odd slides zoom out (1.14 -> 1.08).
        let evenStart = DokiStudioShowcaseMotion.frameTransform(elapsedInSlide: 0, slideIndex: 0, style: .wideRightCinema)
        let evenEnd = DokiStudioShowcaseMotion.frameTransform(
            elapsedInSlide: DokiStudioShowcaseMotion.slideDuration,
            slideIndex: 0,
            style: .wideRightCinema
        )
        let oddStart = DokiStudioShowcaseMotion.frameTransform(elapsedInSlide: 0, slideIndex: 1, style: .wideRightCinema)
        #expect(evenEnd.scale > evenStart.scale)
        #expect(oddStart.scale > evenStart.scale)
    }

    @Test("Studio showcase index wrapping handles negative, zero, and overflow indices")
    func studioShowcaseWrappedIndex() {
        #expect(DokiStudioShowcaseMotion.wrappedIndex(0, count: 0) == 0)
        #expect(DokiStudioShowcaseMotion.wrappedIndex(5, count: 0) == 0)
        #expect(DokiStudioShowcaseMotion.wrappedIndex(-1, count: 4) == 3)
        #expect(DokiStudioShowcaseMotion.wrappedIndex(-5, count: 4) == 3)
        #expect(DokiStudioShowcaseMotion.wrappedIndex(7, count: 4) == 3)
    }

    @Test("Credit collage vertical drift stays strictly inside seamless loop range with opposite parity")
    func creditCollageMotionBoundsAndParity() {
        let tileHeight: CGFloat = 156
        let spacing: CGFloat = 12
        let pitch = tileHeight + spacing
        let cycleHeight = pitch * CGFloat(DokiCreditCollageMotion.tilesPerCycle)
        let styles: [DokiCreditCollageBackdrop.LayoutStyle] = [.fullBleedCentered, .wideFullBleedCentered, .wideRightFeathered]

        for style in styles {
            for col in 0..<5 {
                let speed = DokiCreditCollageMotion.columnSpeed(column: col, style: style)
                if col.isMultiple(of: 2) {
                    #expect(speed < 0, "even columns drift upward")
                } else {
                    #expect(speed > 0, "odd columns drift downward")
                }
                for t in stride(from: 0.0, through: 120.0, by: 2.5) {
                    let offset = DokiCreditCollageMotion.columnOffset(
                        elapsed: t,
                        column: col,
                        style: style,
                        tileHeight: tileHeight,
                        spacing: spacing
                    )
                    #expect(offset >= -cycleHeight - pitch - 0.001)
                    #expect(offset <= -pitch + 0.001)
                }
            }
        }
    }

    @Test("Studio logo layout flags tiny phone wordmarks for text fallback")
    func studioLogoPrefersTextFallback() {
        #expect(StudioLogoLayout.prefersTextFallback(
            bitmapSize: CGSize(width: 127, height: 30),
            limit: CGSize(width: 118, height: 46),
            displayScale: 3,
            maxUpscale: 1.5
        ))
        #expect(!StudioLogoLayout.prefersTextFallback(
            bitmapSize: CGSize(width: 800, height: 234),
            limit: CGSize(width: 248, height: 68),
            displayScale: 3,
            maxUpscale: 1.5
        ))
    }

    @Test("Studio logo negative cache expires after TTL")
    func studioLogoNegativeCacheExpires() {
        let cache = StudioLogoFailureCache()
        let start = Date(timeIntervalSince1970: 1_000)
        cache.markFailed("k1", now: start)
        cache.markFailed("k2", now: start)
        #expect(cache.isFailed("k1", now: start.addingTimeInterval(60)))
        #expect(cache.isAllFailed(["k1", "k2"], now: start.addingTimeInterval(60)))
        #expect(!cache.isFailed("k1", now: start.addingTimeInterval(121)))
        cache.reset()
        #expect(!cache.isFailed("k2", now: start))
    }

    @Test("Hero backdrop horizontal feather always starts strictly inside the image left boundary")
    func heroBackdropFeatherStartsInsideLeftEdge() {
        let canvas = CGSize(width: 1920, height: 1080)
        for clearHeight: CGFloat in [480, 560, 620, 680, 740] {
            let m = DokiHeroBackdrop.computeSharpHeroMetrics(clearHeight: clearHeight, canvasSize: canvas)
            #expect(m.fadeStart > m.leftEdgeRatio + 0.01, "clearHeight \(clearHeight) must never leave a hard left seam")
            #expect(m.fadeQuarter > m.fadeStart)
            #expect(m.fadeMid > m.fadeQuarter)
            #expect(m.fadeThreeQuarter > m.fadeMid)
            #expect(m.fadeEnd > m.fadeThreeQuarter)
            #expect(m.fadeEnd <= 0.96)
        }
    }

    @Test("Cinema metadata formatter aligns Hero copy, sub-minute progress, score share, and episode segments")
    func cinemaMetadataFormatterInvariants() {
        let subject = Subject(
            id: "bgm-1",
            bgmSubjectId: 1,
            title: "学生会也有洞！",
            originalTitle: "生徒会にも穴はある！",
            tagline: "",
            synopsis: "测试简介",
            year: 2026,
            season: "春",
            genres: ["校园", "漫画改", "日常", "搞笑"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "FB7299",
            rating: 7.8,
            totalEpisodes: 12,
            weekday: 4,
            broadcastTime: "23:00",
            followState: .watching,
            updateState: .available,
            isSeasonPick: true
        )
        #expect(DokiCinemaMetadataFormatter.heroMetadataLine(for: subject) == "校园 / 漫画改 / 日常 · 2026 · 全 12 话")
        #expect(DokiCinemaMetadataFormatter.episodeWatchedText(seconds: 0.4) == "已看 1 秒")
        #expect(DokiCinemaMetadataFormatter.episodeWatchedText(seconds: 38) == "已看 38 秒")
        #expect(DokiCinemaMetadataFormatter.episodeWatchedText(seconds: 59) == "已看 59 秒")
        #expect(DokiCinemaMetadataFormatter.episodeWatchedText(seconds: 60) == "已看 1 分钟")
        #expect(DokiCinemaMetadataFormatter.episodeWatchedText(seconds: 755, prefix: "上次看到") == "上次看到 12 分钟")

        #expect(abs(DokiCinemaMetadataFormatter.scoreSharePercentage(count: 25, total: 100) - 25.0) < 0.001)
        #expect(DokiCinemaMetadataFormatter.scoreSharePercentage(count: 0, total: 100) == 0)
        #expect(DokiCinemaMetadataFormatter.scoreSharePercentage(count: 10, total: 0) == 0)

        #expect(DokiCinemaMetadataFormatter.episodeSegments(totalCount: 12).isEmpty)
        #expect(DokiCinemaMetadataFormatter.episodeSegments(totalCount: 24).isEmpty)
        #expect(DokiCinemaMetadataFormatter.episodeSegments(totalCount: 50) == [0..<24, 24..<48, 48..<50])
    }

    @Test("Credit stage policy routes few-work credits to wide still stage")
    func creditStagePolicyRoutesFewWorkCredits() {
        #expect(!DokiCreditStagePolicy.usesWideStillStage(workCount: 0))
        #expect(DokiCreditStagePolicy.usesWideStillStage(workCount: 1))
        #expect(DokiCreditStagePolicy.usesWideStillStage(workCount: 2))
        #expect(DokiCreditStagePolicy.usesWideStillStage(workCount: 3))
        #expect(!DokiCreditStagePolicy.usesWideStillStage(workCount: 4))
        #expect(!DokiCreditStagePolicy.usesWideStillStage(workCount: 42))
    }
}
