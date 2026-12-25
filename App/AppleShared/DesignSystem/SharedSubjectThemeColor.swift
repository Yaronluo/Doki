import SwiftUI
import CoreGraphics
import DokiCore
import DokiUI

struct SubjectHSVColor: Equatable, Sendable {
    let h: Double
    let s: Double
    let b: Double

    func clamped(for scheme: ColorScheme) -> SubjectHSVColor {
        SubjectPosterColorExtractor.clampedColor(h: h, s: s, b: b, scheme: scheme)
    }

    var color: Color {
        Color(hue: h, saturation: s, brightness: b)
    }
}

struct SubjectThemePalette: Equatable, Sendable {
    let heroMelt: Color
    let pageMid: Color
    let pageDeep: Color
    let badgeTint: Color
    let heroMeltHSB: SubjectHSVColor
}

@MainActor
@Observable
fileprivate final class SubjectColorSlot {
    var color: SubjectHSVColor?
    init(_ color: SubjectHSVColor? = nil) { self.color = color }
}

@MainActor
@Observable
final class SubjectPosterColorExtractor {
    static let shared = SubjectPosterColorExtractor()

    private struct PaletteCacheKey: Hashable {
        let subjectID: String
        let scheme: ColorScheme
        let pureBlack: Bool
    }

    private static let maxCachedSubjects = 120

    @ObservationIgnored private var cache: [String: SubjectHSVColor] = [:]
    @ObservationIgnored private var cacheOrder: [String] = []
    @ObservationIgnored private var slots: [String: SubjectColorSlot] = [:]
    @ObservationIgnored private var paletteCache: [PaletteCacheKey: SubjectThemePalette] = [:]
    @ObservationIgnored private var inFlight: Set<String> = []
    @ObservationIgnored private var colorSources: [String: String] = [:]

    init() {}

    private func slot(for subjectID: String) -> SubjectColorSlot {
        if let existing = slots[subjectID] { return existing }
        let created = SubjectColorSlot(cache[subjectID])
        slots[subjectID] = created
        return created
    }

    nonisolated static func clampedColor(
        h: Double,
        s: Double,
        b: Double,
        scheme: ColorScheme
    ) -> SubjectHSVColor {
        let wrappedH = ((h.truncatingRemainder(dividingBy: 1)) + 1).truncatingRemainder(dividingBy: 1)
        switch scheme {
        case .dark:
            return SubjectHSVColor(
                h: wrappedH,
                s: min(max(s, 0.38), 0.64),
                b: min(max(b, 0.24), 0.38)
            )
        case .light:
            return SubjectHSVColor(
                h: wrappedH,
                s: min(max(s, 0.18), 0.36),
                b: min(max(b, 0.90), 0.96)
            )
        @unknown default:
            return SubjectHSVColor(h: wrappedH, s: min(max(s, 0.38), 0.64), b: min(max(b, 0.24), 0.38))
        }
    }

    nonisolated static func hsbToRGB(h: Double, s: Double, b: Double) -> (r: Double, g: Double, b: Double) {
        let wrappedH = ((h.truncatingRemainder(dividingBy: 1)) + 1).truncatingRemainder(dividingBy: 1)
        let clampedS = min(max(s, 0), 1)
        let clampedB = min(max(b, 0), 1)
        let c = clampedB * clampedS
        let hPrime = wrappedH * 6.0
        let x = c * (1.0 - abs(hPrime.truncatingRemainder(dividingBy: 2.0) - 1.0))
        let m = clampedB - c
        let sector = Int(floor(hPrime)) % 6
        let (r1, g1, b1): (Double, Double, Double) = switch sector {
        case 0: (c, x, 0)
        case 1: (x, c, 0)
        case 2: (0, c, x)
        case 3: (0, x, c)
        case 4: (x, 0, c)
        default: (c, 0, x)
        }
        return (r1 + m, g1 + m, b1 + m)
    }

    nonisolated static func relativeLuminance(h: Double, s: Double, b: Double) -> Double {
        let rgb = hsbToRGB(h: h, s: s, b: b)
        func linearize(_ c: Double) -> Double {
            c <= 0.04045 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(rgb.r) + 0.7152 * linearize(rgb.g) + 0.0722 * linearize(rgb.b)
    }

    nonisolated static func themePalette(
        from raw: SubjectHSVColor,
        scheme: ColorScheme,
        pureBlack: Bool = false
    ) -> SubjectThemePalette {
        let wrappedH = ((raw.h.truncatingRemainder(dividingBy: 1)) + 1).truncatingRemainder(dividingBy: 1)
        switch scheme {
        case .light:
            let sat = min(max(raw.s * 0.45, 0.16), 0.30)
            let heroHSB = SubjectHSVColor(h: wrappedH, s: sat, b: 0.90)
            let midHSB = SubjectHSVColor(h: wrappedH, s: max(sat * 0.72, 0.10), b: 0.94)
            let deepHSB = SubjectHSVColor(h: wrappedH, s: max(sat * 0.45, 0.06), b: 0.96)
            let badgeHSB = SubjectHSVColor(h: wrappedH, s: min(max(raw.s, 0.52), 0.78), b: 0.46)
            return SubjectThemePalette(
                heroMelt: heroHSB.color,
                pageMid: midHSB.color,
                pageDeep: deepHSB.color,
                badgeTint: badgeHSB.color,
                heroMeltHSB: heroHSB
            )
        case .dark:
            fallthrough
        @unknown default:
            // Jewel-tone immersive dark palette: keep poster chroma vivid and
            // saturated (especially blues/indigos and crimsons) while clamping
            // relative luminance into [0.055, 0.118] so white foreground copy
            // stays WCAG AAA legible across every hue.
            let sat = min(max(raw.s * 0.96, 0.48), 0.78)
            let targetLuminance = 0.088
            var low = 0.28
            var high = 0.66
            var bHero = 0.44
            for _ in 0..<9 {
                let mid = (low + high) * 0.5
                let lum = relativeLuminance(h: wrappedH, s: sat, b: mid)
                bHero = mid
                if lum < targetLuminance {
                    low = mid
                } else {
                    high = mid
                }
            }
            if relativeLuminance(h: wrappedH, s: sat, b: bHero) < 0.055 {
                bHero = min(0.68, max(bHero, 0.58))
            }
            let lumAtBound = relativeLuminance(h: wrappedH, s: sat, b: bHero)
            if lumAtBound > 0.118 {
                bHero = max(0.28, bHero * 0.92)
            }

            let heroHSB = SubjectHSVColor(h: wrappedH, s: sat, b: bHero)
            let midHSB = SubjectHSVColor(h: wrappedH, s: min(0.84, sat * 1.04), b: max(0.22, bHero * 0.76))
            let deepHSB = SubjectHSVColor(h: wrappedH, s: min(0.82, sat * 0.98), b: max(0.15, bHero * 0.52))
            let badgeHSB = SubjectHSVColor(h: wrappedH, s: min(max(sat * 1.12, 0.52), 0.84), b: 0.92)
            return SubjectThemePalette(
                heroMelt: heroHSB.color,
                pageMid: midHSB.color,
                pageDeep: pureBlack ? .black : deepHSB.color,
                badgeTint: badgeHSB.color,
                heroMeltHSB: heroHSB
            )
        }
    }

    nonisolated static func fallbackHSB(for subject: Subject) -> SubjectHSVColor {
        let cleaned = subject.accentHex
            .trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            .uppercased()
        if cleaned.count == 6, cleaned != "8BB8C8", let rgb = UInt64(cleaned, radix: 16) {
            let r = Double((rgb >> 16) & 0xFF) / 255.0
            let g = Double((rgb >> 8) & 0xFF) / 255.0
            let bl = Double(rgb & 0xFF) / 255.0
            return rgbToHSB(r: r, g: g, b: bl)
        }
        let seed = subject.id.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        let hue = Double(abs(seed) % 360) / 360.0
        return SubjectHSVColor(h: hue, s: 0.46, b: 0.36)
    }

    func ambientColor(for subject: Subject?, scheme: ColorScheme) -> Color {
        themePalette(for: subject, scheme: scheme).heroMelt
    }

    func themePalette(
        for subject: Subject?,
        scheme: ColorScheme,
        pureBlack: Bool = false
    ) -> SubjectThemePalette {
        guard let subject else {
            let fallback = SubjectHSVColor(h: 0.58, s: 0.24, b: 0.34)
            return Self.themePalette(from: fallback, scheme: scheme, pureBlack: pureBlack)
        }
        let extracted = slot(for: subject.id).color
        let key = PaletteCacheKey(subjectID: subject.id, scheme: scheme, pureBlack: pureBlack)
        if let cachedPalette = paletteCache[key] {
            return cachedPalette
        }
        let raw = extracted ?? Self.fallbackHSB(for: subject)
        let palette = Self.themePalette(from: raw, scheme: scheme, pureBlack: pureBlack)
        paletteCache[key] = palette
        return palette
    }

    func rememberHeroColor(_ color: SubjectHSVColor, for id: String) {
        storeExtractedColor(color, for: id)
    }

    private func storeExtractedColor(_ color: SubjectHSVColor, for id: String) {
        if cache[id] == color { return }
        cache[id] = color
        cacheOrder.removeAll { $0 == id }
        cacheOrder.append(id)
        for key in paletteCache.keys where key.subjectID == id {
            paletteCache.removeValue(forKey: key)
        }
        if let existingSlot = slots[id] {
            existingSlot.color = color
        }
        if cacheOrder.count > Self.maxCachedSubjects {
            let overflow = cacheOrder.count - Self.maxCachedSubjects
            let evicted = Array(cacheOrder.prefix(overflow))
            cacheOrder.removeFirst(overflow)
            for evictedID in evicted {
                cache.removeValue(forKey: evictedID)
                slots.removeValue(forKey: evictedID)
                for key in paletteCache.keys where key.subjectID == evictedID {
                    paletteCache.removeValue(forKey: key)
                }
            }
        }
    }

    func primeIfNeeded(
        for subject: Subject,
        preferBackdrop: Bool = false,
        wideURL: URL? = nil,
        allowLegacyBackdrop: Bool = true
    ) async {
        if inFlight.contains(subject.id) { return }
        // A canonical-wide caller with no resolved URL yet must not preserve or
        // introduce a color derived from the legacy mapping image.
        if wideURL == nil, !allowLegacyBackdrop { return }
        if cache[subject.id] != nil {
            if let wideURL {
                if colorSources[subject.id] == wideURL.absoluteString { return }
            } else {
                return
            }
        }
        inFlight.insert(subject.id)
        defer { inFlight.remove(subject.id) }

        let assetName = (preferBackdrop && allowLegacyBackdrop)
            ? (subject.backdropAsset ?? subject.posterAsset)
            : subject.posterAsset

        if wideURL == nil, let asset = assetName,
           let cgImage = PlatformImage.dokiNamed(asset)?.dokiCGImage {
            let extracted = await Task.detached(priority: .utility) {
                Self.extractHSB(from: cgImage)
            }.value
            if let extracted {
                colorSources[subject.id] = "asset:\(asset)"
                storeExtractedColor(extracted, for: subject.id)
                return
            }
        }

        let remoteURL: URL?
        if let wideURL {
            remoteURL = wideURL
        } else if preferBackdrop {
            remoteURL = allowLegacyBackdrop
                ? (subject.backdropURL ?? subject.preferredHeroPosterURL ?? subject.preferredCardPosterURL)
                : (subject.preferredHeroPosterURL ?? subject.preferredCardPosterURL)
        } else {
            remoteURL = subject.preferredHeroPosterURL
        }

        if let url = remoteURL {
            if let cached = DokiArtworkView.cachedImage(at: url), let cgImage = cached.dokiCGImage {
                let extracted = await Task.detached(priority: .utility) {
                    Self.extractHSB(from: cgImage)
                }.value
                if let extracted {
                    colorSources[subject.id] = url.absoluteString
                    storeExtractedColor(extracted, for: subject.id)
                    return
                }
            }
            if let loaded = try? await DokiArtworkView.loadImage(at: url, pixelLimit: 480),
               let cgImage = loaded.dokiCGImage {
                let extracted = await Task.detached(priority: .utility) {
                    Self.extractHSB(from: cgImage)
                }.value
                if let extracted {
                    colorSources[subject.id] = url.absoluteString
                    storeExtractedColor(extracted, for: subject.id)
                    return
                }
            }
        }

        colorSources[subject.id] = "fallback"
        storeExtractedColor(Self.fallbackHSB(for: subject), for: subject.id)
    }

    nonisolated static func extractHSB(from cgImage: CGImage) -> SubjectHSVColor? {
        let width = 24
        let height = 24
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: width * height * bytesPerPixel)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        struct BucketSample {
            let hsb: SubjectHSVColor
            let weight: Double
        }

        let bucketCount = 24
        var bucketWeights = [Double](repeating: 0, count: bucketCount)
        var bucketSamples: [[BucketSample]] = Array(repeating: [], count: bucketCount)
        var chromaticWeightSum = 0.0

        for y in 0..<height {
            let lowerHalfBoost = y >= 11 ? 1.40 : 1.0
            for x in 0..<width {
                let idx = (y * width + x) * bytesPerPixel
                let alpha = Double(pixels[idx + 3]) / 255.0
                guard alpha > 0.2 else { continue }
                let r = min(1, Double(pixels[idx]) / 255.0 / alpha)
                let g = min(1, Double(pixels[idx + 1]) / 255.0 / alpha)
                let b = min(1, Double(pixels[idx + 2]) / 255.0 / alpha)
                let hsb = rgbToHSB(r: r, g: g, b: b)
                guard hsb.b >= 0.10 else { continue }
                guard !(hsb.s < 0.12 || (hsb.s < 0.18 && hsb.b > 0.88)) else { continue }

                let weight = pow(hsb.s, 1.35) * (0.35 + 0.65 * min(hsb.b, 0.85)) * lowerHalfBoost
                let bucket = min(bucketCount - 1, max(0, Int(hsb.h * Double(bucketCount)) % bucketCount))
                bucketWeights[bucket] += weight
                bucketSamples[bucket].append(BucketSample(hsb: hsb, weight: weight))
                chromaticWeightSum += weight
            }
        }

        guard chromaticWeightSum > 0 else {
            return SubjectHSVColor(h: 0.58, s: 0.24, b: 0.34)
        }

        var bestCenter = 0
        var bestWindowWeight = -1.0
        for i in 0..<bucketCount {
            let prev = (i - 1 + bucketCount) % bucketCount
            let next = (i + 1) % bucketCount
            let windowWeight = bucketWeights[prev] + bucketWeights[i] + bucketWeights[next]
            if windowWeight > bestWindowWeight {
                bestWindowWeight = windowWeight
                bestCenter = i
            }
        }

        let winningIndices = [
            (bestCenter - 1 + bucketCount) % bucketCount,
            bestCenter,
            (bestCenter + 1) % bucketCount
        ]

        var sumSin = 0.0
        var sumCos = 0.0
        var sumSat = 0.0
        var sumBri = 0.0
        var clusterWeight = 0.0
        for bucketIndex in winningIndices {
            for sample in bucketSamples[bucketIndex] {
                let angle = sample.hsb.h * 2.0 * .pi
                sumSin += sin(angle) * sample.weight
                sumCos += cos(angle) * sample.weight
                sumSat += sample.hsb.s * sample.weight
                sumBri += sample.hsb.b * sample.weight
                clusterWeight += sample.weight
            }
        }

        guard clusterWeight > 0 else {
            return SubjectHSVColor(h: 0.58, s: 0.24, b: 0.34)
        }
        var hue = atan2(sumSin, sumCos) / (2.0 * .pi)
        if hue < 0 { hue += 1 }
        return SubjectHSVColor(h: hue, s: sumSat / clusterWeight, b: sumBri / clusterWeight)
    }

    nonisolated private static func rgbToHSB(r: Double, g: Double, b: Double) -> SubjectHSVColor {
        let maxC = max(r, g, b)
        let minC = min(r, g, b)
        let delta = maxC - minC
        let brightness = maxC
        let saturation = maxC > 0 ? delta / maxC : 0
        var hue = 0.0
        if delta > 0.0001 {
            if maxC == r {
                hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxC == g {
                hue = (b - r) / delta + 2
            } else {
                hue = (r - g) / delta + 4
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        return SubjectHSVColor(h: hue, s: saturation, b: brightness)
    }
}

struct SharedFullPageThemeBackground: View {
    let subject: Subject?
    var incomingSubject: Subject? = nil
    var transitionProgress: Double = 0
    var pullDown: CGFloat = 0
    var preferBackdrop: Bool = false
    var wideURL: URL? = nil
    var allowLegacyBackdrop: Bool = true

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var extractor = SubjectPosterColorExtractor.shared

    nonisolated static func gradientEndPoint(pullDown: CGFloat, viewportHeight: CGFloat) -> UnitPoint {
        let safeHeight = max(1, viewportHeight)
        let clampedPull = max(0, pullDown)
        return UnitPoint(x: 0.5, y: 1 + clampedPull / safeHeight)
    }

    var body: some View {
        let palette = extractor.themePalette(for: subject, scheme: scheme, pureBlack: pureBlack)
        GeometryReader { geometry in
            let endPoint = Self.gradientEndPoint(pullDown: pullDown, viewportHeight: geometry.size.height)
            ZStack {
                themeGradient(palette, endPoint: endPoint)
                if transitionProgress > 0, let incomingSubject {
                    themeGradient(
                        extractor.themePalette(for: incomingSubject, scheme: scheme, pureBlack: pureBlack),
                        endPoint: endPoint
                    )
                    .opacity(transitionProgress)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: "\(subject?.id ?? "")|\(wideURL?.absoluteString ?? "")") {
            if let subject {
                await extractor.primeIfNeeded(
                    for: subject,
                    preferBackdrop: preferBackdrop,
                    wideURL: wideURL,
                    allowLegacyBackdrop: allowLegacyBackdrop
                )
            }
        }
        .task(id: incomingSubject?.id) {
            if let incomingSubject {
                await extractor.primeIfNeeded(
                    for: incomingSubject,
                    preferBackdrop: preferBackdrop,
                    allowLegacyBackdrop: allowLegacyBackdrop
                )
            }
        }
    }

    @ViewBuilder
    private func themeGradient(_ palette: SubjectThemePalette, endPoint: UnitPoint) -> some View {
        if reduceTransparency {
            LinearGradient(
                stops: [
                    .init(color: palette.heroMelt, location: 0.0),
                    .init(color: palette.pageMid, location: 0.55),
                    .init(color: palette.pageDeep, location: 1.0)
                ],
                startPoint: .top,
                endPoint: endPoint
            )
        } else {
            LinearGradient(
                stops: [
                    .init(color: palette.heroMelt, location: 0.00),
                    .init(color: palette.heroMelt, location: 0.44),
                    .init(color: palette.pageMid, location: 0.74),
                    .init(color: palette.pageDeep, location: 1.00)
                ],
                startPoint: .top,
                endPoint: endPoint
            )
        }
    }
}
