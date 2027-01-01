import CoreGraphics
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Removes opaque white/near-white outer backgrounds from studio JPEG logos via
/// border-connected flood fill + smooth edge feathering, then tightly trims
/// transparent margins so wordmark logos sit naturally on gallery tiles.
public enum StudioLogoProcessor {
    private final class CacheBox: @unchecked Sendable {
        let cache: NSCache<NSString, PlatformImage> = {
            let c = NSCache<NSString, PlatformImage>()
            c.countLimit = 128
            c.totalCostLimit = 48 * 1024 * 1024
            return c
        }()
    }

    private static let cacheBox = CacheBox()

    public static func cachedProcessed(forKey key: String) -> PlatformImage? {
        cacheBox.cache.object(forKey: key as NSString)
    }

    public static func storeProcessed(_ image: PlatformImage, forKey key: String) {
        cacheBox.cache.setObject(image, forKey: key as NSString, cost: image.dokiByteCost)
    }

    public static func process(
        _ source: PlatformImage,
        cacheKey: String? = nil,
        darkSurface: Bool = false,
        maxDimension: Int = 480,
        renderingStyle: StudioLogoRenderingStyle = .brandColor
    ) -> PlatformImage {
        if let cacheKey, let hit = cachedProcessed(forKey: cacheKey) {
            return hit
        }
        guard let cgSource = platformCGImage(from: source),
              let processedCG = processCGImage(
                cgSource,
                darkSurface: darkSurface,
                maxDimension: maxDimension,
                renderingStyle: renderingStyle
              ) else {
            return source
        }
        let result = platformImage(from: processedCG)
        if let cacheKey {
            storeProcessed(result, forKey: cacheKey)
        }
        return result
    }

    /// Core pixel pipeline:
    /// 1. Render into normalized 8-bit RGBA (capped at `maxDimension`, default 480px).
    /// 2. If already transparent, skip knockout and only trim wasted margins.
    /// 3. Verify >= 62% of border pixels are light neutral (protects photos/dark art).
    /// 4. Border-seeded 4-connected BFS flood fill knocks out exterior white/near-white
    ///    while preserving white interiors enclosed by outlines (e.g. Passione, A-1).
    /// 5. 2-ring anti-aliased edge feathering removes JPEG white halos.
    /// 6. When `darkSurface == true` on cutout/transparent logos with dark neutral ink
    ///    (excluding solid dark badges/photos), knock out trapped white counters inside
    ///    dark strokes and smoothly lift dark ink to crisp off-white while keeping
    ///    colorful emblems untouched.
    /// 7. Tight bounding-box crop removes empty outer padding.
    public static func processCGImage(
        _ source: CGImage,
        darkSurface: Bool = false,
        maxDimension: Int = 480,
        renderingStyle: StudioLogoRenderingStyle = .brandColor
    ) -> CGImage? {
        let srcW = source.width
        let srcH = source.height
        guard srcW >= 4, srcH >= 4 else { return source }

        // Card logos render at ~354px and studio hero logos at ~600px on a 3×
        // iPhone. The old fixed 480 cap silently downscaled the hero after the
        // caller had already paid for an 800px decode, so keep the cap tied to
        // the requested rendition instead.
        let maxDim = max(64, maxDimension)
        let scale: Double = max(srcW, srcH) > maxDim
            ? Double(maxDim) / Double(max(srcW, srcH))
            : 1.0
        let width = max(4, Int((Double(srcW) * scale).rounded()))
        let height = max(4, Int((Double(srcH) * scale).rounded()))
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }

        ctx.interpolationQuality = .high
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Unpremultiply into straight RGBA for accurate color/luma thresholds.
        let totalPixels = width * height
        var transparentCount = 0
        for i in 0..<totalPixels {
            let idx = i * 4
            let a = pixels[idx + 3]
            if a < 245 {
                transparentCount += 1
            }
            if a > 0 && a < 255 {
                let af = Float(a)
                pixels[idx] = UInt8(min(255, Int(Float(pixels[idx]) * 255.0 / af)))
                pixels[idx + 1] = UInt8(min(255, Int(Float(pixels[idx + 1]) * 255.0 / af)))
                pixels[idx + 2] = UInt8(min(255, Int(Float(pixels[idx + 2]) * 255.0 / af)))
            }
        }

        let alreadyTransparent = Double(transparentCount) / Double(totalPixels) > 0.06
        var didKnockOutWhiteExterior = false

        if !alreadyTransparent {
            func isLightBackground(_ pixelIndex: Int, minLuma: Int, maxChroma: Int) -> Bool {
                let idx = pixelIndex * 4
                let a = Int(pixels[idx + 3])
                if a < 16 { return true }
                let r = Int(pixels[idx])
                let g = Int(pixels[idx + 1])
                let b = Int(pixels[idx + 2])
                let hi = max(r, max(g, b))
                let lo = min(r, min(g, b))
                let chroma = hi - lo
                let luma = (r * 299 + g * 587 + b * 114) / 1000
                return luma >= minLuma && chroma <= maxChroma
            }

            // Check border pixels to confirm this is a white/light-backdrop logo.
            var borderTotal = 0
            var borderLight = 0
            for x in 0..<width {
                borderTotal += 2
                if isLightBackground(x, minLuma: 222, maxChroma: 26) { borderLight += 1 }
                if isLightBackground((height - 1) * width + x, minLuma: 222, maxChroma: 26) { borderLight += 1 }
            }
            if height > 2 {
                for y in 1..<(height - 1) {
                    borderTotal += 2
                    if isLightBackground(y * width, minLuma: 222, maxChroma: 26) { borderLight += 1 }
                    if isLightBackground(y * width + (width - 1), minLuma: 222, maxChroma: 26) { borderLight += 1 }
                }
            }

            let borderRatio = borderTotal > 0 ? Double(borderLight) / Double(borderTotal) : 0
            if borderRatio >= 0.62 {
                var visited = [Bool](repeating: false, count: totalPixels)
                var queue: [Int] = []
                queue.reserveCapacity(totalPixels / 2)

                func enqueueIfBackground(_ p: Int) {
                    guard !visited[p], isLightBackground(p, minLuma: 220, maxChroma: 28) else { return }
                    visited[p] = true
                    queue.append(p)
                }

                for x in 0..<width {
                    enqueueIfBackground(x)
                    enqueueIfBackground((height - 1) * width + x)
                }
                if height > 2 {
                    for y in 1..<(height - 1) {
                        enqueueIfBackground(y * width)
                        enqueueIfBackground(y * width + (width - 1))
                    }
                }

                var head = 0
                while head < queue.count {
                    let p = queue[head]
                    head += 1
                    let x = p % width
                    let y = p / width
                    if x > 0 { enqueueIfBackground(p - 1) }
                    if x + 1 < width { enqueueIfBackground(p + 1) }
                    if y > 0 { enqueueIfBackground(p - width) }
                    if y + 1 < height { enqueueIfBackground(p + width) }
                }

                // Only apply if flood fill did not erase the entire image.
                if head > 0 && head < Int(Double(totalPixels) * 0.992) {
                    didKnockOutWhiteExterior = true
                    for p in queue {
                        let idx = p * 4
                        pixels[idx] = 0
                        pixels[idx + 1] = 0
                        pixels[idx + 2] = 0
                        pixels[idx + 3] = 0
                    }

                    // Soft anti-aliased halo suppression on pixels touching knocked-out background (2 rings).
                    //
                    // The old luma/chroma threshold missed colored anti-aliased
                    // edges (light blue around ShoPro, light red around MADHOUSE)
                    // and left an opaque white fringe that reads as over-sharpening
                    // on a dark card. Estimate coverage against the white source
                    // background from the minimum channel, then unmatte the color
                    // so the edge becomes transparent glyph color instead of a
                    // pale halo.
                    var currentRing = visited
                    for _ in 0..<2 {
                        var nextRing = currentRing
                        for y in 0..<height {
                            for x in 0..<width {
                                let p = y * width + x
                                guard !currentRing[p] else { continue }
                                let touchesBg =
                                    (x > 0 && currentRing[p - 1]) ||
                                    (x + 1 < width && currentRing[p + 1]) ||
                                    (y > 0 && currentRing[p - width]) ||
                                    (y + 1 < height && currentRing[p + width])
                                guard touchesBg else { continue }

                                let idx = p * 4
                                let r = Int(pixels[idx])
                                let g = Int(pixels[idx + 1])
                                let b = Int(pixels[idx + 2])
                                // C = a*F + (1-a)*white. The minimum channel is
                                // the best single-sample estimate of the white
                                // contribution; saturated logo colors have one
                                // near-zero channel.
                                let coverage = 1.0 - Double(min(r, min(g, b))) / 255.0
                                guard coverage < 0.995 else { continue }
                                let newAlpha = UInt8(min(255, max(0, Int((coverage * 255.0).rounded()))))
                                pixels[idx + 3] = min(pixels[idx + 3], newAlpha)
                                if newAlpha > 0 {
                                    let a = Double(newAlpha) / 255.0
                                    func unmatte(_ c: Int) -> UInt8 {
                                        let value = (Double(c) - (1.0 - a) * 255.0) / a
                                        return UInt8(min(255, max(0, Int(value.rounded()))))
                                    }
                                    pixels[idx] = unmatte(r)
                                    pixels[idx + 1] = unmatte(g)
                                    pixels[idx + 2] = unmatte(b)
                                }
                                if newAlpha < 24 {
                                    nextRing[p] = true
                                }
                            }
                        }
                        currentRing = nextRing
                    }
                }
            }
        }

        // Compute tight bounding box of visible foreground pixels.
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        for y in 0..<height {
            for x in 0..<width {
                let a = pixels[(y * width + x) * 4 + 3]
                if a >= 20 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }

        // Adapt dark-ink cutout/transparent logos so black/charcoal wordmarks stay
        // crisp on dark glass surfaces while colorful emblems and solid dark badges
        // (such as black rectangular emblems with white lettering) remain untouched.
        if (darkSurface || renderingStyle == .monochromeWhite),
           (didKnockOutWhiteExterior || alreadyTransparent),
           maxX >= minX, maxY >= minY {
            let bboxW = maxX - minX + 1
            let bboxH = maxY - minY + 1
            let bboxArea = max(1, bboxW * bboxH)
            var opaqueCount = 0
            var darkNeutralCount = 0
            var brightNeutralCount = 0
            var chromaticCount = 0

            for y in minY...maxY {
                for x in minX...maxX {
                    let idx = (y * width + x) * 4
                    let a = Int(pixels[idx + 3])
                    guard a >= 32 else { continue }
                    opaqueCount += 1
                    let r = Int(pixels[idx])
                    let g = Int(pixels[idx + 1])
                    let b = Int(pixels[idx + 2])
                    let chroma = max(r, max(g, b)) - min(r, min(g, b))
                    let luma = (r * 299 + g * 587 + b * 114) / 1000
                    if chroma > 40 {
                        chromaticCount += 1
                    }
                    if luma < 110 && chroma <= 46 {
                        darkNeutralCount += 1
                    }
                    if luma >= 205 && chroma <= 32 {
                        brightNeutralCount += 1
                    }
                }
            }

            let opaqueRatio = Double(opaqueCount) / Double(bboxArea)
            let darkShare = Double(darkNeutralCount) / Double(max(1, opaqueCount))
            let brightShare = Double(brightNeutralCount) / Double(max(1, opaqueCount))
            let chromaticShare = Double(chromaticCount) / Double(max(1, opaqueCount))
            let isSolidDarkBadge = opaqueRatio > 0.78 && darkShare > 0.35
            // A logo can be a dark wordmark printed on a large white plate (for
            // example Aniplex's white letter tiles). If we lift that dark ink to
            // off-white while the enclosed plate is also white, the mark becomes
            // white-on-white and loses the brand's contrast. Keep the original
            // plate + ink for those light-plate marks; they are already readable
            // on a dark surface and no counter knockout is needed.
            let isLightPlateLogo = brightShare >= 0.20

            if !isSolidDarkBadge && !isLightPlateLogo && darkShare >= 0.04 {
                // 1) Knock out trapped white letter counters (e.g. 'a', 'o', 'e', 'A', 'P')
                //    enclosed specifically by dark neutral strokes (never chromatic emblems).
                if didKnockOutWhiteExterior {
                    let maxCounterArea = max(24, Int(Double(bboxArea) * 0.14))
                    var counterVisited = [Bool](repeating: false, count: totalPixels)
                    var removedMask = [Bool](repeating: false, count: totalPixels)
                    var anyRemoved = false

                    func isBrightNeutral(_ p: Int) -> Bool {
                        let idx = p * 4
                        let a = Int(pixels[idx + 3])
                        guard a >= 180 else { return false }
                        let r = Int(pixels[idx])
                        let g = Int(pixels[idx + 1])
                        let b = Int(pixels[idx + 2])
                        let chroma = max(r, max(g, b)) - min(r, min(g, b))
                        let luma = (r * 299 + g * 587 + b * 114) / 1000
                        return luma >= 215 && chroma <= 32
                    }

                    for y in minY...maxY {
                        for x in minX...maxX {
                            let start = y * width + x
                            guard !counterVisited[start], isBrightNeutral(start) else { continue }

                            var component: [Int] = [start]
                            counterVisited[start] = true
                            var cHead = 0
                            var darkBoundary = 0
                            var chromaticBoundary = 0
                            var touchesTransparentBorder = false

                            while cHead < component.count {
                                let p = component[cHead]
                                cHead += 1
                                let px = p % width
                                let py = p / width

                                let neighbors = [
                                    px > minX ? p - 1 : -1,
                                    px < maxX ? p + 1 : -1,
                                    py > minY ? p - width : -1,
                                    py < maxY ? p + width : -1
                                ]
                                for n in neighbors {
                                    if n < 0 {
                                        touchesTransparentBorder = true
                                        continue
                                    }
                                    if isBrightNeutral(n) {
                                        if !counterVisited[n] {
                                            counterVisited[n] = true
                                            component.append(n)
                                        }
                                    } else {
                                        let nIdx = n * 4
                                        let na = Int(pixels[nIdx + 3])
                                        if na < 64 {
                                            touchesTransparentBorder = true
                                        } else {
                                            let nr = Int(pixels[nIdx])
                                            let ng = Int(pixels[nIdx + 1])
                                            let nb = Int(pixels[nIdx + 2])
                                            let nChroma = max(nr, max(ng, nb)) - min(nr, min(ng, nb))
                                            let nLuma = (nr * 299 + ng * 587 + nb * 114) / 1000
                                            if nChroma > 50 {
                                                chromaticBoundary += 1
                                            } else if nLuma < 135 {
                                                darkBoundary += 1
                                            }
                                        }
                                    }
                                }
                            }

                            let boundaryTotal = darkBoundary + chromaticBoundary
                            if !touchesTransparentBorder,
                               component.count <= maxCounterArea,
                               darkBoundary > 0,
                               boundaryTotal > 0,
                               Double(darkBoundary) / Double(boundaryTotal) >= 0.75 {
                                anyRemoved = true
                                for p in component {
                                    let idx = p * 4
                                    pixels[idx] = 0
                                    pixels[idx + 1] = 0
                                    pixels[idx + 2] = 0
                                    pixels[idx + 3] = 0
                                    removedMask[p] = true
                                }
                            }
                        }
                    }

                    // Soft 1-ring feathering along knocked-out counter rims.
                    if anyRemoved {
                        for y in minY...maxY {
                            for x in minX...maxX {
                                let p = y * width + x
                                guard !removedMask[p] else { continue }
                                let touchesRemoved =
                                    (x > minX && removedMask[p - 1]) ||
                                    (x < maxX && removedMask[p + 1]) ||
                                    (y > minY && removedMask[p - width]) ||
                                    (y < maxY && removedMask[p + width])
                                guard touchesRemoved else { continue }

                                let idx = p * 4
                                let a = Int(pixels[idx + 3])
                                guard a > 0 else { continue }
                                let r = Int(pixels[idx])
                                let g = Int(pixels[idx + 1])
                                let b = Int(pixels[idx + 2])
                                let chroma = max(r, max(g, b)) - min(r, min(g, b))
                                let luma = (r * 299 + g * 587 + b * 114) / 1000
                                if luma >= 165 && chroma <= 36 {
                                    let clamped = min(240, max(165, luma))
                                    let t = Double(240 - clamped) / Double(240 - 165)
                                    let newAlpha = UInt8(min(255, max(0, Int((t * 255.0).rounded()))))
                                    pixels[idx + 3] = min(pixels[idx + 3], newAlpha)
                                }
                            }
                        }
                    }
                }

                // 2) Lift dark neutral ink smoothly to luminous off-white, and gently
                //    raise very dark chromatic ink (e.g. deep navy wordmarks) while
                //    leaving vibrant colored emblems untouched.
                if renderingStyle == .brandColor {
                    for y in minY...maxY {
                        for x in minX...maxX {
                            let idx = (y * width + x) * 4
                            let a = Int(pixels[idx + 3])
                            guard a > 0 else { continue }
                            let r = Int(pixels[idx])
                            let g = Int(pixels[idx + 1])
                            let b = Int(pixels[idx + 2])
                            let chroma = max(r, max(g, b)) - min(r, min(g, b))
                            let luma = (r * 299 + g * 587 + b * 114) / 1000

                            if chroma <= 44 && luma < 150 {
                                let invLuma = min(246, max(150, 244 - Int((Double(luma) * 0.62).rounded())))
                                let neutralWeight = min(1.0, max(0.0, Double(44 - chroma) / 20.0))
                                let liftedR = min(255, r + (invLuma - luma))
                                let liftedG = min(255, g + (invLuma - luma))
                                let liftedB = min(255, b + (invLuma - luma))
                                pixels[idx] = UInt8(min(255, max(0, Int((Double(invLuma) * neutralWeight + Double(liftedR) * (1.0 - neutralWeight)).rounded()))))
                                pixels[idx + 1] = UInt8(min(255, max(0, Int((Double(invLuma) * neutralWeight + Double(liftedG) * (1.0 - neutralWeight)).rounded()))))
                                pixels[idx + 2] = UInt8(min(255, max(0, Int((Double(invLuma) * neutralWeight + Double(liftedB) * (1.0 - neutralWeight)).rounded()))))
                            } else if chroma > 44 && luma < 72 {
                                let boost = Int((Double(72 - luma) * 1.15).rounded())
                                pixels[idx] = UInt8(min(255, r + boost))
                                pixels[idx + 1] = UInt8(min(255, g + boost))
                                pixels[idx + 2] = UInt8(min(255, b + boost))
                            }
                        }
                    }
                }
            }

            // 3) Apple TV+ luminous pure-white silhouette pass for cinema heroes.
            //    Preserves anti-aliased edge coverage while separating enclosed
            //    light plates (Aniplex), boxed badges with white lettering, and
            //    inner emblem details (e.g. KyoAni center cutout) via frosted alpha.
            if renderingStyle == .monochromeWhite {
                let isBoxedWhiteOnDark = opaqueRatio > 0.50
                    && brightShare >= 0.12
                    && (darkShare + chromaticShare) >= 0.35
                    && !isLightPlateLogo
                let hasInnerBrightMarkOnChromatic = !isLightPlateLogo
                    && !isBoxedWhiteOnDark
                    && chromaticShare >= 0.25
                    && brightShare >= 0.015

                for y in minY...maxY {
                    for x in minX...maxX {
                        let idx = (y * width + x) * 4
                        let a = Int(pixels[idx + 3])
                        guard a > 0 else { continue }
                        let r = Int(pixels[idx])
                        let g = Int(pixels[idx + 1])
                        let b = Int(pixels[idx + 2])
                        let chroma = max(r, max(g, b)) - min(r, min(g, b))
                        let luma = (r * 299 + g * 587 + b * 114) / 1000

                        var alphaScale = 1.0
                        if isLightPlateLogo && darkShare >= 0.05 {
                            // Dark glyph on light plate: keep ink at 100% crisp white,
                            // turn the enclosing white tile into a subtle 24% frosted plate.
                            if chroma <= 34 && luma >= 170 {
                                let t = min(1.0, max(0.0, Double(luma - 170) / 30.0))
                                alphaScale = 1.0 - t * 0.76
                            }
                        } else if isBoxedWhiteOnDark {
                            // Bright lettering on dark/colored badge: keep lettering at 100%
                            // crisp white, turn the outer badge fill into 28% frosted glass.
                            if !(chroma <= 34 && luma >= 200) {
                                let t = chroma <= 34
                                    ? min(1.0, max(0.0, Double(200 - luma) / 30.0))
                                    : 1.0
                                alphaScale = 1.0 - t * 0.72
                            }
                        } else if hasInnerBrightMarkOnChromatic {
                            // Etch opaque white inner cutouts inside chromatic emblems so
                            // they remain legible instead of merging into a solid disc.
                            if chroma <= 24 && luma >= 225 {
                                let t = min(1.0, max(0.0, Double(luma - 225) / 25.0))
                                alphaScale = 1.0 - t * 0.82
                            }
                        }

                        pixels[idx] = 255
                        pixels[idx + 1] = 255
                        pixels[idx + 2] = 255
                        pixels[idx + 3] = UInt8(min(255, max(0, Int((Double(a) * alphaScale).rounded()))))
                    }
                }
            }
        }

        // Re-premultiply RGBA before constructing output CGImage.
        for i in 0..<totalPixels {
            let idx = i * 4
            let a = Int(pixels[idx + 3])
            if a == 0 {
                pixels[idx] = 0
                pixels[idx + 1] = 0
                pixels[idx + 2] = 0
            } else if a < 255 {
                pixels[idx] = UInt8((Int(pixels[idx]) * a + 127) / 255)
                pixels[idx + 1] = UInt8((Int(pixels[idx + 1]) * a + 127) / 255)
                pixels[idx + 2] = UInt8((Int(pixels[idx + 2]) * a + 127) / 255)
            }
        }

        guard let outCtx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ), let fullImage = outCtx.makeImage() else {
            return nil
        }

        guard maxX >= minX, maxY >= minY else { return fullImage }
        let pad = 2
        let cropX = max(0, minX - pad)
        let cropY = max(0, minY - pad)
        let cropW = min(width - cropX, (maxX - minX + 1) + pad * 2)
        let cropH = min(height - cropY, (maxY - minY + 1) + pad * 2)
        let cropRect = CGRect(x: cropX, y: cropY, width: cropW, height: cropH)
        return fullImage.cropping(to: cropRect) ?? fullImage
    }

    private static func platformCGImage(from image: PlatformImage) -> CGImage? {
        #if os(macOS)
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        #else
        return image.cgImage
        #endif
    }

    private static func platformImage(from cgImage: CGImage) -> PlatformImage {
        #if os(macOS)
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        #else
        return UIImage(cgImage: cgImage)
        #endif
    }
}
