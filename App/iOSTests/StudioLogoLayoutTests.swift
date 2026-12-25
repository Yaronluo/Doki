import CoreGraphics
import DokiUI
import UIKit
import XCTest

final class StudioLogoLayoutTests: XCTestCase {
    func testFittedSizeUsesNativeResolutionCap() {
        // An 800px-wide Aniplex crop fits the 200×62pt hero and stays sharp.
        let hero = StudioLogoLayout.fittedSize(
            bitmapSize: CGSize(width: 800, height: 234),
            limit: CGSize(width: 200, height: 62),
            displayScale: 3,
            maxUpscale: 1.5
        )
        XCTAssertEqual(hero.width, 200)
        XCTAssertEqual(hero.height, 59)

        // A 169px TRIGGER wordmark is only 56pt natively on a 3× screen. The
        // 1.5× cap shows it at 85pt instead of blowing it up to 118pt.
        let trigger = StudioLogoLayout.fittedSize(
            bitmapSize: CGSize(width: 169, height: 34),
            limit: CGSize(width: 118, height: 46),
            displayScale: 3,
            maxUpscale: 1.5
        )
        XCTAssertEqual(trigger.width, 85)
        XCTAssertEqual(trigger.height, 17)

        // A 127px Dentsu wordmark was previously stretched 2.8× to fill the
        // card; the cap keeps it near native.
        let dentsu = StudioLogoLayout.fittedSize(
            bitmapSize: CGSize(width: 127, height: 30),
            limit: CGSize(width: 118, height: 46),
            displayScale: 3,
            maxUpscale: 1.5
        )
        XCTAssertEqual(dentsu.width, 64)
        XCTAssertEqual(dentsu.height, 15)

        // Square logos are bounded by the 46pt tile height, not the pixel cap.
        let square = StudioLogoLayout.fittedSize(
            bitmapSize: CGSize(width: 160, height: 160),
            limit: CGSize(width: 118, height: 46),
            displayScale: 3,
            maxUpscale: 1.5
        )
        XCTAssertEqual(square.width, 46)
        XCTAssertEqual(square.height, 46)
    }

    func testPrefersTextFallbackForTinyWordmarks() {
        XCTAssertTrue(
            StudioLogoLayout.prefersTextFallback(
                bitmapSize: CGSize(width: 169, height: 34),
                limit: CGSize(width: 118, height: 46),
                displayScale: 3,
                maxUpscale: 1.5
            )
        )
        XCTAssertTrue(
            StudioLogoLayout.prefersTextFallback(
                bitmapSize: CGSize(width: 127, height: 30),
                limit: CGSize(width: 118, height: 46),
                displayScale: 3,
                maxUpscale: 1.5
            )
        )
        XCTAssertFalse(
            StudioLogoLayout.prefersTextFallback(
                bitmapSize: CGSize(width: 324, height: 83),
                limit: CGSize(width: 118, height: 46),
                displayScale: 3,
                maxUpscale: 1.5
            )
        )
        XCTAssertFalse(
            StudioLogoLayout.prefersTextFallback(
                bitmapSize: CGSize(width: 800, height: 234),
                limit: CGSize(width: 200, height: 62),
                displayScale: 3,
                maxUpscale: 1.5
            )
        )
        XCTAssertFalse(
            StudioLogoLayout.prefersTextFallback(
                bitmapSize: CGSize(width: 169, height: 34),
                limit: CGSize(width: 118, height: 46),
                displayScale: 3,
                maxUpscale: nil
            )
        )
    }

    func testFittedSizeKeepsLegacyBehaviourWithoutCap() {
        let legacy = StudioLogoLayout.fittedSize(
            bitmapSize: CGSize(width: 127, height: 30),
            limit: CGSize(width: 118, height: 46),
            displayScale: 3,
            maxUpscale: nil
        )
        XCTAssertEqual(legacy.width, 118)
        XCTAssertEqual(legacy.height, 28)
    }

    func testFittedSizeUsesPlatformDisplayScale() {
        let mac = StudioLogoLayout.fittedSize(
            bitmapSize: CGSize(width: 127, height: 30),
            limit: CGSize(width: 118, height: 46),
            displayScale: 2,
            maxUpscale: 1.5
        )
        XCTAssertEqual(mac.width, 95)
        XCTAssertEqual(mac.height, 23)
    }

    func testDarkProcessingKeepsInkOnAnEnclosedLightPlate() throws {
        // Aniplex-style mark: black glyph on a white tile enclosed by a colored
        // outline. Lifting the glyph would make it white-on-white.
        let plate = try makeImage(width: 200, height: 100) { ctx in
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
            ctx.setStrokeColor(red: 0.82, green: 0.16, blue: 0.30, alpha: 1)
            ctx.setLineWidth(4)
            ctx.stroke(CGRect(x: 20, y: 20, width: 160, height: 60))
            ctx.setFillColor(red: 0.03, green: 0.03, blue: 0.04, alpha: 1)
            ctx.fill(CGRect(x: 55, y: 42, width: 90, height: 16))
        }
        let plateOutput = try XCTUnwrap(
            StudioLogoProcessor.processCGImage(plate, darkSurface: true, maxDimension: 480)
        )
        let plateCenter = try centerPixel(of: plateOutput)
        XCTAssertLessThan(plateCenter, 90, "Black ink on a white brand plate must stay dark")

        // A plain black wordmark on white has no light plate left after the
        // exterior knockout, so the dark-surface lift should still make it
        // white for readability.
        let wordmark = try makeImage(width: 200, height: 60) { ctx in
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 60))
            ctx.setFillColor(red: 0.03, green: 0.03, blue: 0.04, alpha: 1)
            // A cross rather than a solid bar: the transparent gaps keep the
            // tight bbox from looking like a solid dark badge.
            ctx.fill(CGRect(x: 20, y: 24, width: 160, height: 12))
            ctx.fill(CGRect(x: 95, y: 0, width: 10, height: 60))
        }
        let wordmarkOutput = try XCTUnwrap(
            StudioLogoProcessor.processCGImage(wordmark, darkSurface: true, maxDimension: 480)
        )
        let wordmarkCenter = try centerPixel(of: wordmarkOutput)
        XCTAssertGreaterThan(wordmarkCenter, 200, "A plain dark wordmark should lift to off-white")
    }

    private func makeImage(width: Int, height: Int, draw: (CGContext) -> Void) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        draw(ctx)
        return try XCTUnwrap(ctx.makeImage())
    }

    private func centerPixel(of image: CGImage) throws -> Int {
        let crop = try XCTUnwrap(image.cropping(to: CGRect(
            x: image.width / 2,
            y: image.height / 2,
            width: 1,
            height: 1
        )))
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let a = Int(pixel[3])
        guard a > 0 else { return -1 }
        let r = Int(pixel[0]) * 255 / a
        let g = Int(pixel[1]) * 255 / a
        let b = Int(pixel[2]) * 255 / a
        return (r * 299 + g * 587 + b * 114) / 1000
    }

    func testDisplayStateRejectsOtherAppearanceMode() throws {
        let url = try XCTUnwrap(URL(string: "https://lain.bgm.tv/r/800/pic/crt/l/a.jpg"))
        XCTAssertTrue(
            StudioLogoDisplayState.isCurrent(
                url: url,
                displayedURL: url,
                displayedDarkSurface: false,
                darkSurface: false
            )
        )
        XCTAssertFalse(
            StudioLogoDisplayState.isCurrent(
                url: url,
                displayedURL: url,
                displayedDarkSurface: false,
                darkSurface: true
            ),
            "A light-processed Aniplex tile must not be reused on a dark surface"
        )
        XCTAssertFalse(
            StudioLogoDisplayState.isCurrent(
                url: url,
                displayedURL: try XCTUnwrap(URL(string: "https://lain.bgm.tv/r/800/pic/crt/l/b.jpg")),
                displayedDarkSurface: true,
                darkSurface: true
            )
        )
    }

    func testCachedPhaseFallsBackToUnavailableInsteadOfMonogram() throws {
        let tinyURL = try XCTUnwrap(URL(string: "https://lain.bgm.tv/r/400/pic/crt/l/ios-tiny-phase-test.jpg"))
        let tiny = try makeImage(width: 127, height: 30) { ctx in
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 127, height: 30))
            ctx.setFillColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1)
            ctx.fill(CGRect(x: 8, y: 8, width: 20, height: 14))
            ctx.fill(CGRect(x: 48, y: 8, width: 20, height: 14))
            ctx.fill(CGRect(x: 88, y: 8, width: 20, height: 14))
        }
        let tinyKey = DokiStudioLogoView.cacheKey(for: tinyURL, limit: 480, darkSurface: true)
        _ = StudioLogoProcessor.process(
            UIImage(cgImage: tiny),
            cacheKey: tinyKey,
            darkSurface: true,
            maxDimension: 480
        )
        XCTAssertEqual(
            DokiStudioLogoView.cachedPhase(
                for: [tinyURL],
                pixelLimit: 480,
                darkSurface: true,
                maxLogoSize: CGSize(width: 118, height: 46),
                displayScale: 3,
                maxUpscale: 1.5
            ),
            .unavailable,
            "Tiny low-resolution logos must fall back to text instead of drawing a monogram badge"
        )

        let largeURL = try XCTUnwrap(URL(string: "https://image.tmdb.org/t/p/w780/ios-large-phase-test.png"))
        let large = try makeImage(width: 800, height: 234) { ctx in
            ctx.setFillColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 60, width: 800, height: 114))
        }
        let largeKey = DokiStudioLogoView.cacheKey(for: largeURL, limit: 800, darkSurface: true)
        _ = StudioLogoProcessor.process(
            UIImage(cgImage: large),
            cacheKey: largeKey,
            darkSurface: true,
            maxDimension: 800
        )
        XCTAssertEqual(
            DokiStudioLogoView.cachedPhase(
                for: [largeURL],
                pixelLimit: 800,
                darkSurface: true,
                maxLogoSize: CGSize(width: 248, height: 68),
                displayScale: 3,
                maxUpscale: 1.5
            ),
            .loaded
        )
    }

    func testShowcaseMotionKeepsSafeZeroGapBoundsAndWrapsIndices() {
        XCTAssertEqual(DokiStudioShowcaseMotion.wrappedIndex(0, count: 5), 0)
        XCTAssertEqual(DokiStudioShowcaseMotion.wrappedIndex(5, count: 5), 0)
        XCTAssertEqual(DokiStudioShowcaseMotion.wrappedIndex(-1, count: 5), 4)
        XCTAssertEqual(DokiStudioShowcaseMotion.wrappedIndex(3, count: 0), 0)

        for slide in 0..<4 {
            for elapsed in stride(from: 0.0, through: DokiStudioShowcaseMotion.slideDuration, by: 1.5) {
                let ios = DokiStudioShowcaseMotion.frameTransform(
                    elapsedInSlide: elapsed,
                    slideIndex: slide,
                    style: .portraitBrandMist
                )
                XCTAssertGreaterThanOrEqual(ios.scale, 1.08)
                XCTAssertLessThanOrEqual(ios.scale, 1.14)
                XCTAssertLessThanOrEqual(abs(ios.offsetX), 11.01)
                XCTAssertLessThanOrEqual(abs(ios.offsetY), 5.01)

                let wide = DokiStudioShowcaseMotion.frameTransform(
                    elapsedInSlide: elapsed,
                    slideIndex: slide,
                    style: .wideRightCinema
                )
                XCTAssertGreaterThanOrEqual(wide.scale, 1.08)
                XCTAssertLessThanOrEqual(wide.scale, 1.14)
                XCTAssertLessThanOrEqual(abs(wide.offsetX), 16.01)
                XCTAssertLessThanOrEqual(abs(wide.offsetY), 6.01)
            }
        }
    }
}
