import CoreGraphics
import DokiAppCore
import DokiCore
import DokiUI
import SwiftUI
import UIKit
import XCTest
@testable import Doki

/// tvOS-specific studio-logo regressions. The shared processor/layout tests
/// live in the iOS bundle because that is where the 3× upscale cap originated;
/// this suite proves the Apple TV surfaces use the same TMDB override and that
/// the 1× TV render does not silently adopt the phone-only 1.5× cap.
@MainActor
final class StudioLogoRenderingTests: XCTestCase {
    private func makeModel() throws -> AppModel {
        let suiteName = "com.doki.tv.studio-logo.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        model.installDiscoveryFixtures()
        model.installDiscoveryCurationFixtures()
        return model
    }

    /// Apple TV renders at 1920×1080 points (1×), so a 169 px TRIGGER
    /// wordmark is not stretched 2–3× like it is on a 3× iPhone. The legacy
    /// fill behaviour stays intentional on TV and must not inherit the phone
    /// cap; this pins both branches of `StudioLogoLayout`.
    func testTVLayoutUsesLegacyFillWithoutPhoneUpscaleCap() {
        let trigger = CGSize(width: 169, height: 34)
        let tile = CGSize(width: 260, height: 102)

        let tvFill = StudioLogoLayout.fittedSize(
            bitmapSize: trigger,
            limit: tile,
            displayScale: 1,
            maxUpscale: nil
        )
        XCTAssertEqual(tvFill.width, 260)
        XCTAssertEqual(tvFill.height, 52)
        XCTAssertFalse(
            StudioLogoLayout.prefersTextFallback(
                bitmapSize: trigger,
                limit: tile,
                displayScale: 1,
                maxUpscale: nil
            )
        )

        // The phone cap is display-scale aware: the same bitmap on a 3×
        // iPhone stays near native instead of filling the wider tile.
        let phoneCap = StudioLogoLayout.fittedSize(
            bitmapSize: trigger,
            limit: CGSize(width: 118, height: 46),
            displayScale: 3,
            maxUpscale: 1.5
        )
        XCTAssertEqual(phoneCap.width, 85)
        XCTAssertEqual(phoneCap.height, 17)
    }

    /// The detail shelf and the studio page read the same
    /// `studioLogoOverrides` dictionary. A TMDB wordmark resolved for a
    /// person page must also replace the Bangumi raster on the shelf.
    func testTVStudioLogoOverrideFeedsShelfAndProfileHero() throws {
        let model = try makeModel()
        let subject = try XCTUnwrap(model.library.subjects.first)
        let bangumiURL = try XCTUnwrap(
            URL(string: "https://lain.bgm.tv/r/600/pic/crt/l/tv-studio-mappa-test.jpg")
        )
        let tmdbURL = try XCTUnwrap(
            URL(string: "https://image.tmdb.org/t/p/w780/tv-studio-mappa-test.png")
        )

        model.staffCredits[subject.id] = [
            CatalogCredit(
                id: 7357,
                name: "MAPPA",
                type: 2,
                relation: "动画制作",
                images: .init(large: bangumiURL.absoluteString)
            ),
            CatalogCredit(id: 1001, name: "山田尚子", type: 1, relation: "监督")
        ]

        let before = try XCTUnwrap(model.subjectStudios(for: subject.id).first)
        XCTAssertEqual(before.personID, 7357)
        XCTAssertNotEqual(before.imageURL, tmdbURL)
        XCTAssertEqual(model.subjectPersonalStaff(for: subject.id).map(\.name), ["山田尚子"])

        model.studioLogoOverrides[7357] = tmdbURL

        let after = try XCTUnwrap(model.subjectStudios(for: subject.id).first)
        XCTAssertEqual(after.imageURL, tmdbURL)
        XCTAssertEqual(after.displayName, before.displayName)

        let profile = StudioProfileBrowseModel(
            app: model,
            target: .person(id: 7357, fallbackName: "MAPPA")
        )
        XCTAssertEqual(profile.logoURL, tmdbURL)
        XCTAssertEqual(profile.heroLogoURLs.first, tmdbURL)
        XCTAssertTrue(profile.heroLogoURLs.allSatisfy(StudioProfileBrowseModel.isHighQualityHeroLogoURL))
        XCTAssertEqual(profile.facts.personID, 7357)

        // Bangumi person avatars must be excluded from heroLogoURLs so low-res
        // user uploads fall back to crisp editorial typography instead of blur.
        XCTAssertFalse(StudioProfileBrowseModel.isHighQualityHeroLogoURL(bangumiURL))
        XCTAssertTrue(StudioProfileBrowseModel.isHighQualityHeroLogoURL(tmdbURL))
    }

    /// Renders the real TV detail card and studio profile page in both
    /// appearances with a seeded transparent TMDB-style wordmark, so the
    /// evidence shows what the Apple TV actually draws (not just that the
    /// model returned a URL).
    func testTVStudioSurfacesRenderLightAndDarkWithTMDBLogo() async throws {
        let model = try makeModel()
        let subject = try XCTUnwrap(model.library.subjects.first)
        let tmdbURL = try XCTUnwrap(
            URL(string: "https://image.tmdb.org/t/p/w780/tv-studio-render-test.png")
        )
        model.staffCredits[subject.id] = [
            CatalogCredit(
                id: 7357,
                name: "MAPPA",
                type: 2,
                relation: "动画制作",
                images: .init(large: tmdbURL.absoluteString)
            )
        ]
        model.studioLogoOverrides[7357] = tmdbURL
        let studio = try XCTUnwrap(model.subjectStudios(for: subject.id).first)

        let logo = Self.makeWordmark(width: 800, height: 200)
        for limit in [420, 480, 640, 800] {
            for dark in [false, true] {
                _ = StudioLogoProcessor.process(
                    logo,
                    cacheKey: DokiStudioLogoView.cacheKey(
                        for: tmdbURL,
                        limit: limit,
                        darkSurface: dark
                    ),
                    darkSurface: dark,
                    maxDimension: limit
                )
            }
            _ = StudioLogoProcessor.process(
                logo,
                cacheKey: DokiStudioLogoView.cacheKey(
                    for: tmdbURL,
                    limit: limit,
                    darkSurface: true,
                    renderingStyle: .monochromeWhite
                ),
                darkSurface: true,
                maxDimension: limit,
                renderingStyle: .monochromeWhite
            )
        }

        try await render(
            AnyView(
                VStack(spacing: 24) {
                    Text("出品与制作方")
                        .font(.system(size: 24, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    TVDetailStudioCard(
                        studio: studio,
                        accentHex: subject.accentHex,
                        focused: false
                    )
                }
                .padding(40)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(dokiHex: "2B2B1F"))
            ),
            scheme: .dark,
            size: CGSize(width: 640, height: 360),
            name: "tv-detail-studio-card-dark"
        )

        try await render(
            AnyView(
                VStack(spacing: 24) {
                    Text("出品与制作方")
                        .font(.system(size: 24, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    TVDetailStudioCard(
                        studio: studio,
                        accentHex: subject.accentHex,
                        focused: false
                    )
                }
                .padding(40)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(dokiHex: "E6D8D5"))
            ),
            scheme: .light,
            size: CGSize(width: 640, height: 360),
            name: "tv-detail-studio-card-light"
        )

        for (name, scheme) in [
            ("tv-studio-profile-dark", ColorScheme.dark),
            ("tv-studio-profile-light", .light)
        ] {
            try await render(
                AnyView(
                    TVStudioProfileView(
                        model: model,
                        target: .person(id: 7357, fallbackName: "MAPPA"),
                        route: .studioPerson(personID: 7357, fallbackName: "MAPPA")
                    )
                ),
                scheme: scheme,
                size: CGSize(width: 1920, height: 1080),
                name: name,
                settleMilliseconds: 900
            )
        }

        // Missing / unresolved studio logo: clean big title fallback, never a monogram tile.
        for (name, scheme) in [
            ("tv-studio-profile-text-fallback-dark", ColorScheme.dark),
            ("tv-studio-profile-text-fallback-light", .light)
        ] {
            try await render(
                AnyView(
                    TVStudioProfileView(
                        model: model,
                        target: .person(id: 8888, fallbackName: "独立制作社"),
                        route: .studioPerson(personID: 8888, fallbackName: "独立制作社")
                    )
                ),
                scheme: scheme,
                size: CGSize(width: 1920, height: 1080),
                name: name,
                settleMilliseconds: 900
            )
        }
    }

    func testTransparentDarkWordmarkLiftsForDarkGlass() throws {
        let logo = Self.makeWordmark(width: 800, height: 200)
        let source = try XCTUnwrap(logo.cgImage)
        let dark = try XCTUnwrap(
            StudioLogoProcessor.processCGImage(source, darkSurface: true, maxDimension: 480)
        )
        let center = try Self.firstOpaquePixel(of: dark)
        XCTAssertGreaterThan(
            center,
            180,
            "A transparent dark TMDB wordmark must lift to off-white on dark glass"
        )
        let light = try XCTUnwrap(
            StudioLogoProcessor.processCGImage(source, darkSurface: false, maxDimension: 480)
        )
        let lightCenter = try Self.firstOpaquePixel(of: light)
        XCTAssertLessThan(
            lightCenter,
            120,
            "The same wordmark must stay dark on a light surface"
        )
    }

    private static func firstOpaquePixel(of image: CGImage) throws -> Int {
        let y = image.height / 2
        for x in 0..<image.width {
            let crop = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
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
            guard a > 200 else { continue }
            let r = Int(pixel[0]) * 255 / a
            let g = Int(pixel[1]) * 255 / a
            let b = Int(pixel[2]) * 255 / a
            return (r * 299 + g * 587 + b * 114) / 1000
        }
        return -1
    }

    private func render(
        _ view: AnyView,
        scheme: ColorScheme,
        size: CGSize,
        name: String,
        settleMilliseconds: Int = 500
    ) async throws {
        let windowScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first
        let host = UIHostingController(rootView: view.environment(\.colorScheme, scheme))
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let window: UIWindow
        if let windowScene {
            window = UIWindow(windowScene: windowScene)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: size))
        }
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(settleMilliseconds))

        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { _ in
            window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
        let data = try XCTUnwrap(image.pngData())
        XCTAssertFalse(data.isEmpty)
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private static func makeWordmark(width: Int, height: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: width, height: height),
            format: format
        )
        return renderer.image { ctx in
            let ink = UIColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1)
            ctx.cgContext.setFillColor(ink.cgColor)
            // A thin letter-spaced wordmark with a small accent block, close
            // to the stroke coverage and aspect ratio of TMDB company logos.
            // Keep the coverage below the processor's "solid dark badge"
            // threshold so this exercises the transparent-ink lift path.
            for index in 0..<8 {
                ctx.cgContext.fill(
                    CGRect(x: 40 + index * 84, y: 76, width: 44, height: 48)
                )
            }
            UIColor(red: 0.93, green: 0.30, blue: 0.04, alpha: 1).setFill()
            ctx.cgContext.fill(CGRect(x: 712, y: 76, width: 48, height: 48))
        }
    }
}
