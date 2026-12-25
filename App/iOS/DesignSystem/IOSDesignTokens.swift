#if os(iOS)
import SwiftUI
import UIKit
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import DokiCore
import DokiUI

enum IOSPalette {
    static func background(for scheme: ColorScheme, pureBlack: Bool = false) -> Color {
        if scheme == .dark {
            return pureBlack ? .black : Color(dokiHex: "0A0A0C")
        }
        return Color(dokiHex: "F5F5F7")
    }

    static func surface(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(dokiHex: "161619") : .white
    }

    static func elevatedSurface(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(dokiHex: "232328") : Color(dokiHex: "E9E9EE")
    }

    static func hairline(for scheme: ColorScheme) -> Color {
        scheme == .dark ? .white.opacity(0.11) : .black.opacity(0.08)
    }

    /// Reserved strictly for playback progress bars, active tab underlines, and live/today dots.
    static let accent = DokiTheme.accent

    static let ratingGold = Color(dokiHex: "F5A623")

    static func primaryCTABackground(for scheme: ColorScheme) -> Color {
        scheme == .dark ? .white : Color(dokiHex: "111113")
    }

    static func primaryCTAForeground(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(dokiHex: "0A0A0C") : .white
    }

    static func secondaryCTABackground(for scheme: ColorScheme) -> Color {
        scheme == .dark ? .white.opacity(0.15) : .black.opacity(0.07)
    }

    static func secondaryCTAForeground(for scheme: ColorScheme) -> Color {
        scheme == .dark ? .white : Color(dokiHex: "111113")
    }
}

enum IOSMetrics {
    static let horizontalPadding: CGFloat = 16
    static let sectionSpacing: CGFloat = 26
    static let posterRadius: CGFloat = 8
    static let stillRadius: CGFloat = 8
    static let heroRadius: CGFloat = 18
    static let buttonRadius: CGFloat = 8

    static let gridColumns = 3
    static let gridSpacing: CGFloat = 10
    static let gridCardWidth: CGFloat = 116.6
    static let gridCardHeight: CGFloat = 175

    static let shelfCardWidth: CGFloat = 112
    static let shelfCardHeight: CGFloat = 168

    static let bottomScrollPadding: CGFloat = 44
}

typealias IOSHSVColor = SubjectHSVColor
typealias IOSPosterColorExtractor = SubjectPosterColorExtractor

struct IOSFullPageThemeBackground: View {
    let subject: Subject?
    var incomingSubject: Subject? = nil
    var transitionProgress: Double = 0
    var pullDown: CGFloat = 0

    nonisolated static func gradientEndPoint(pullDown: CGFloat, viewportHeight: CGFloat) -> UnitPoint {
        SharedFullPageThemeBackground.gradientEndPoint(pullDown: pullDown, viewportHeight: viewportHeight)
    }

    var body: some View {
        SharedFullPageThemeBackground(
            subject: subject,
            incomingSubject: incomingSubject,
            transitionProgress: transitionProgress,
            pullDown: pullDown,
            preferBackdrop: false
        )
    }
}

struct IOSAmbientHeaderBackdrop: View {
    let subject: Subject?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var extractor = IOSPosterColorExtractor.shared

    var body: some View {
        let base = IOSPalette.background(for: scheme, pureBlack: pureBlack)
        let tint = reduceTransparency ? base : extractor.ambientColor(for: subject, scheme: scheme)
        LinearGradient(
            stops: [
                .init(color: tint.opacity(scheme == .dark ? 0.92 : 0.72), location: 0.0),
                .init(color: tint.opacity(scheme == .dark ? 0.42 : 0.28), location: 0.48),
                .init(color: base, location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 460)
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: subject?.id)
        .task(id: subject?.id) {
            if let subject {
                await extractor.primeIfNeeded(for: subject)
            }
        }
    }
}

struct IOSHeroPosterKey: Hashable, Sendable {
    let id: String
    let thumbnail: URL?
    let original: URL?
    let portrait: URL?
    let asset: String?
    let accentHex: String
    let isRealCatalog: Bool

    init(_ subject: Subject, detailPortrait: URL? = nil) {
        id = subject.id
        thumbnail = subject.preferredCardPosterURL
        original = subject.preferredHeroPosterURL
        portrait = detailPortrait ?? subject.detailPortraitURL ?? subject.heroPortraitURL
        asset = subject.posterAsset
        accentHex = subject.accentHex
        isRealCatalog = subject.isRealCatalog
    }
}

enum IOSHeroPosterQuality: Int, Sendable {
    case thumbnail, original, tmdbPortrait
}

struct IOSPreparedHeroPoster: Sendable {
    let image: CGImage
    let color: IOSHSVColor?
    let quality: IOSHeroPosterQuality
    let soften: Bool
}

/// Synchronous `@MainActor` cache for already-rendered hero/detail posters so
/// pushed detail views display frame-0 artwork immediately with zero blank flash
/// or redundant fade-in when the poster was already prepared (e.g. on Discover Hero).
@MainActor
final class IOSHeroPosterCache {
    static let shared = IOSHeroPosterCache()

    struct CacheKey: Hashable {
        let subjectID: String
        let portraitURL: URL?
        let originalURL: URL?
        let soften: Bool
    }

    private var storage: [CacheKey: IOSPreparedHeroPoster] = [:]
    private var order: [CacheKey] = []
    private let capacity: Int

    init(capacity: Int = 14) {
        self.capacity = max(1, capacity)
    }

    static func cacheKey(for posterKey: IOSHeroPosterKey, soften: Bool) -> CacheKey {
        CacheKey(
            subjectID: posterKey.id,
            portraitURL: posterKey.portrait,
            originalURL: posterKey.original,
            soften: soften
        )
    }

    func poster(for posterKey: IOSHeroPosterKey, soften: Bool) -> IOSPreparedHeroPoster? {
        let exact = Self.cacheKey(for: posterKey, soften: soften)
        if let hit = storage[exact] {
            return hit
        }
        if let portrait = posterKey.portrait {
            if let match = storage.first(where: {
                $0.key.subjectID == posterKey.id
                    && $0.key.soften == soften
                    && $0.key.portraitURL == portrait
            })?.value {
                return match
            }
        }
        if let original = posterKey.original, posterKey.portrait == nil {
            if let match = storage.first(where: {
                $0.key.subjectID == posterKey.id
                    && $0.key.soften == soften
                    && $0.key.originalURL == original
                    && $0.value.quality == .original
            })?.value {
                return match
            }
        }
        return nil
    }

    func store(_ poster: IOSPreparedHeroPoster, for posterKey: IOSHeroPosterKey) {
        let key = Self.cacheKey(for: posterKey, soften: poster.soften)
        storage[key] = poster
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > capacity {
            let evicted = order.removeFirst()
            storage.removeValue(forKey: evicted)
        }
    }

    func removeAll() {
        storage.removeAll()
        order.removeAll()
    }
}

/// Bake the soft lower blur outside the main actor. Paging and detail composite
/// opaque bitmaps before container masking, so crossfades stay linear in alpha.
actor IOSHeroPosterRenderer {
    static let shared = IOSHeroPosterRenderer()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var cache: [String: IOSPreparedHeroPoster] = [:]
    private var cacheOrder: [String] = []
    private let maxCached = 16

    func render(_ source: CGImage, quality: IOSHeroPosterQuality, soften: Bool) -> IOSPreparedHeroPoster? {
        let key = "\(ObjectIdentifier(source).hashValue)|\(quality.rawValue)|\(soften)"
        if let hit = cache[key] {
            return hit
        }
        let image = CIImage(cgImage: source)
        let width = min(image.extent.width, image.extent.height / 1.5).rounded(.down)
        let height = min(image.extent.height, width * 1.5).rounded(.down)
        guard width > 0, height > 0 else { return nil }
        let bounds = CGRect(x: (image.extent.width - width) / 2, y: image.extent.height - height, width: width, height: height).integral
        let portrait = image.cropped(to: bounds)
        let artwork: CIImage
        if soften {
            let downscale: CGFloat = 0.25
            let downsampled = portrait.transformed(by: CGAffineTransform(scaleX: downscale, y: downscale))
            let downBounds = downsampled.extent
            let blurredSmall = downsampled.clampedToExtent()
                .applyingGaussianBlur(sigma: width * downscale * 0.055)
                .cropped(to: downBounds)
            let blurred = blurredSmall
                .transformed(by: CGAffineTransform(scaleX: 1 / downscale, y: 1 / downscale))
                .cropped(to: bounds)
            // Keep the top ~48% crisp for the character/art focal area, then
            // build a silky progressive soft-focus halo across 48%–74% right
            // behind and around the title logo (matching the 映匣 depth feel).
            artwork = blend(
                portrait, over: blurred, mask: gradient(in: bounds, opaqueAt: 0.52, transparentAt: 0.26)
            )
        } else {
            artwork = portrait
        }
        guard let output = context.createCGImage(artwork, from: bounds, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
        let prepared = IOSPreparedHeroPoster(image: output, color: IOSPosterColorExtractor.extractHSB(from: source), quality: quality, soften: soften)
        cache[key] = prepared
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        if cacheOrder.count > maxCached {
            let evicted = cacheOrder.removeFirst()
            cache.removeValue(forKey: evicted)
        }
        return prepared
    }

    private func gradient(in bounds: CGRect, opaqueAt: CGFloat, transparentAt: CGFloat) -> CIImage {
        let filter = CIFilter.linearGradient()
        filter.point0 = CGPoint(x: bounds.midX, y: bounds.minY + bounds.height * opaqueAt)
        filter.point1 = CGPoint(x: bounds.midX, y: bounds.minY + bounds.height * transparentAt)
        filter.color0 = .white
        filter.color1 = .black
        return filter.outputImage?.cropped(to: bounds) ?? CIImage(color: .white).cropped(to: bounds)
    }

    private func blend(_ image: CIImage, over background: CIImage, mask: CIImage) -> CIImage {
        let filter = CIFilter.blendWithMask()
        filter.inputImage = image
        filter.backgroundImage = background
        filter.maskImage = mask
        return filter.outputImage ?? image
    }
}

enum IOSHeroArtworkMetrics {
    static func heroHeight(forWidth width: CGFloat) -> CGFloat {
        width < 600 ? width * 1.58 : min(720, width * 0.65)
    }

    static func discoverHeroStageHeight(forWidth width: CGFloat) -> CGFloat {
        width < 600 ? width * 1.68 : min(720, width * 0.65)
    }

    static func detailTitleTopClearance(forWidth width: CGFloat) -> CGFloat {
        width < 600 ? width * 0.94 : min(340, width * 0.28)
    }

    static var posterFadeMask: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: .black, location: 0.00),
                .init(color: .black, location: 0.62),
                .init(color: .black.opacity(0.66), location: 0.74),
                .init(color: .black.opacity(0.26), location: 0.84),
                .init(color: .black.opacity(0.06), location: 0.91),
                .init(color: .clear, location: 0.96)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static func statusBarScrim(for scheme: ColorScheme) -> LinearGradient {
        LinearGradient(
            colors: [scheme == .dark ? .black.opacity(0.25) : .white.opacity(0.36), .clear],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

private struct IOSDetailGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let reduceTransparency: Bool
    let scheme: ColorScheme
    let tint: Color?

    private var glassStyle: Glass {
        var glass: Glass = interactive ? .regular.interactive() : .regular
        if let tint {
            glass = glass.tint(tint)
        }
        return glass
    }

    func body(content: Content) -> some View {
        if !reduceTransparency, #available(iOS 26.0, *) {
            content.glassEffect(glassStyle, in: shape)
        } else {
            content
                .background(IOSPalette.secondaryCTABackground(for: scheme), in: shape)
                .overlay {
                    shape.strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.6)
                }
        }
    }
}

struct IOSGlassGroupContainer<Content: View>: View {
    var spacing: CGFloat = 8
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @ViewBuilder let content: () -> Content

    var body: some View {
        if !reduceTransparency, #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

extension View {
    func iosDetailGlassSurface<S: InsettableShape>(
        in shape: S,
        interactive: Bool = true,
        reduceTransparency: Bool,
        scheme: ColorScheme,
        tint: Color? = nil
    ) -> some View {
        modifier(
            IOSDetailGlassModifier(
                shape: shape,
                interactive: interactive,
                reduceTransparency: reduceTransparency,
                scheme: scheme,
                tint: tint
            )
        )
    }
}
#endif
