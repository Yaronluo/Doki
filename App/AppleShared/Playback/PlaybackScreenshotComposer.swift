import AVFoundation
import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import DokiDanmaku
import DokiVideoEnhance
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

/// Extracts a real video frame (supporting both HLS via `AVPlayerItemVideoOutput` and
/// progressive MP4 via `AVAssetImageGenerator`), composites active danmaku items honoring
/// user display preferences, saves a temp PNG (with automatic pruning), and copies it to
/// the system clipboard. Never fabricates a synthetic placeholder frame on capture failure.
enum PlaybackScreenshotComposer {
    struct CaptureResult: Sendable {
        let message: String
        let fileURL: URL?
    }

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    @MainActor
    static func capture(
        player: AVPlayer,
        includeDanmaku: Bool,
        mediaTime: Double,
        timeline: DanmakuTimeline? = nil,
        preferences: DanmakuPreferences? = nil,
        liveFrame: CGImage? = nil
    ) async -> String {
        await captureResult(
            player: player,
            includeDanmaku: includeDanmaku,
            mediaTime: mediaTime,
            timeline: timeline,
            preferences: preferences,
            liveFrame: liveFrame
        ).message
    }

    @MainActor
    static func captureResult(
        player: AVPlayer,
        includeDanmaku: Bool,
        mediaTime: Double,
        timeline: DanmakuTimeline? = nil,
        preferences: DanmakuPreferences? = nil,
        liveFrame: CGImage? = nil
    ) async -> CaptureResult {
        guard let item = player.currentItem else {
            return CaptureResult(message: "无媒体，无法截图", fileURL: nil)
        }

        let baseImage: CGImage?
        if let liveFrame {
            baseImage = liveFrame
        } else if let outputFrame = await captureFrameFromVideoOutput(item: item) {
            baseImage = outputFrame
        } else {
            let generator = AVAssetImageGenerator(asset: item.asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .init(seconds: 0.25, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = .init(seconds: 0.25, preferredTimescale: 600)
            let time = CMTime(seconds: max(0, mediaTime), preferredTimescale: 600)
            baseImage = try? await generate(generator, at: time)
        }

        guard let baseImage else {
            return CaptureResult(message: "当前流暂无法截取视频画面，请稍候重试", fileURL: nil)
        }

        let prefs = (preferences ?? DanmakuPreferences()).normalized()
        let activeItems = includeDanmaku ? visibleDanmakuItems(at: mediaTime, timeline: timeline, preferences: prefs) : []
        let finalImage: CGImage
        if includeDanmaku, !activeItems.isEmpty,
           let merged = composite(base: baseImage, items: activeItems, mediaTime: mediaTime, preferences: prefs) {
            finalImage = merged
        } else {
            finalImage = baseImage
        }

        pruneOldScreenshots()
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-shot-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(4)).png")
        let saved = savePNG(finalImage, to: fileURL)

        #if os(iOS)
        let image = UIImage(cgImage: finalImage)
        UIPasteboard.general.image = image
        let note = includeDanmaku
            ? (activeItems.isEmpty ? "已截帧到剪贴板（当前无弹幕）" : "已合成 \(activeItems.count) 条弹幕并复制截图")
            : "已截帧并复制到剪贴板"
        return CaptureResult(message: note, fileURL: saved ? fileURL : nil)
        #elseif os(macOS)
        let image = NSImage(cgImage: finalImage, size: NSSize(width: finalImage.width, height: finalImage.height))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        let note = includeDanmaku
            ? (activeItems.isEmpty ? "已截帧到剪贴板（当前无弹幕）" : "已合成 \(activeItems.count) 条弹幕截图到剪贴板")
            : "已截帧到剪贴板"
        return CaptureResult(message: note, fileURL: saved ? fileURL : nil)
        #else
        return CaptureResult(message: "截图完成", fileURL: saved ? fileURL : nil)
        #endif
    }

    /// Captures a clean raw `CGImage` of the current playback frame without writing to disk
    /// or modifying the system clipboard (used by AI companion frame questions).
    @MainActor
    static func captureRawCGImage(
        player: AVPlayer,
        mediaTime: Double,
        liveFrame: CGImage? = nil
    ) async -> CGImage? {
        if let liveFrame {
            return liveFrame
        }
        guard let item = player.currentItem else { return nil }
        if let outputFrame = await captureFrameFromVideoOutput(item: item) {
            return outputFrame
        }
        let generator = AVAssetImageGenerator(asset: item.asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .init(seconds: 0.25, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = .init(seconds: 0.25, preferredTimescale: 600)
        let time = CMTime(seconds: max(0, mediaTime), preferredTimescale: 600)
        return try? await generate(generator, at: time)
    }

    @MainActor
    private static func captureFrameFromVideoOutput(item: AVPlayerItem) async -> CGImage? {
        let acquired = VideoEnhancementOutputRegistry.acquireVideoOutput(on: item)
        let output = acquired.output
        defer {
            VideoEnhancementOutputRegistry.releaseTemporaryVideoOutput(
                output,
                from: item,
                created: acquired.created,
                keepAttached: VideoEnhancementStore.shared.hasAnyRequestedEnhancement
            )
        }
        let maxAttempts = acquired.created ? 4 : 1
        for attempt in 0..<maxAttempts {
            let itemTime = item.currentTime()
            if itemTime.isValid, !itemTime.isIndefinite {
                let offsets: [Double] = [0, -0.04, 0.04]
                for delta in offsets {
                    let t = CMTimeAdd(itemTime, CMTime(seconds: delta, preferredTimescale: 600))
                    if let buffer = output.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) {
                        var ciImage = CIImage(cvPixelBuffer: buffer)
                        if let track = item.tracks.first(where: { $0.assetTrack?.mediaType == .video })?.assetTrack {
                            let transform = track.preferredTransform
                            if !transform.isIdentity {
                                ciImage = ciImage.transformed(by: transform)
                            }
                        }
                        if let cg = ciContext.createCGImage(ciImage, from: ciImage.extent) {
                            return cg
                        }
                    }
                }
            }
            if attempt + 1 < maxAttempts {
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
        return nil
    }

    private static func visibleDanmakuItems(
        at mediaTime: Double,
        timeline: DanmakuTimeline?,
        preferences: DanmakuPreferences
    ) -> [DanmakuItem] {
        guard let timeline, preferences.enabled else { return [] }
        let prepared = timeline.prepared(for: preferences)
        let scrollLifespan = max(2.5, 9.0 / max(0.5, preferences.speedScale))
        let fixedLifespan = 4.0
        let windowStart = mediaTime - max(scrollLifespan, fixedLifespan)
        return prepared.items.filter { item in
            let mode = item.mode ?? .scroll
            switch mode {
            case .scroll where !preferences.showsScroll: return false
            case .top where !preferences.showsTop: return false
            case .bottom where !preferences.showsBottom: return false
            default: break
            }
            let lifespan = mode == .scroll ? scrollLifespan : fixedLifespan
            return item.timeSeconds >= windowStart
                && item.timeSeconds <= mediaTime
                && (mediaTime - item.timeSeconds) <= lifespan
        }
        .prefix(preferences.density.maximumOnScreen)
        .map { $0 }
    }

    private static func composite(
        base: CGImage,
        items: [DanmakuItem],
        mediaTime: Double,
        preferences: DanmakuPreferences
    ) -> CGImage? {
        let width = base.width
        let height = base.height
        guard width > 0, height > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: width * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: width, height: height))

        let fontSize = CGFloat(max(18, Double(height) * 0.036 * preferences.fontScale))
        let alpha = CGFloat(min(1.0, max(0.25, preferences.opacity)))
        let subtitleReserve: CGFloat = (preferences.area == .full && preferences.avoidsSubtitleArea) ? 0.12 : 0.0
        let usableFraction = max(0.20, CGFloat(preferences.area.normalizedHeight) - subtitleReserve)
        let lineHeight = fontSize * 1.20 + CGFloat(preferences.lineSpacing.extraPadding) * (CGFloat(height) / 720.0)
        let maxLanes = max(3, Int((CGFloat(height) * usableFraction) / max(1, lineHeight)))
        let scrollLifespan = max(2.5, 9.0 / max(0.5, preferences.speedScale))
        let fontName: CFString = switch preferences.fontWeight {
        case .regular: "PingFangSC-Regular" as CFString
        case .medium: "PingFangSC-Medium" as CFString
        case .semibold: "PingFangSC-Semibold" as CFString
        case .bold: "PingFangSC-Semibold" as CFString
        }
        let font = CTFontCreateWithName(fontName, fontSize, nil)
        var scrollLane = 0
        var topLane = 0
        var bottomLane = 0

        for item in items {
            let color = cgColor(rgb: item.colorRGB, alpha: alpha, preserveColor: preferences.showsColor)
            var attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
            ]
            if preferences.strokeWidth > 0.01 {
                let strokeColor = CGColor(red: 0, green: 0, blue: 0, alpha: alpha * 0.88)
                attrs[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = strokeColor
                attrs[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = -preferences.strokeWidth * 1.5
            }
            let attrString = NSAttributedString(string: item.text, attributes: attrs)
            let line = CTLineCreateWithAttributedString(attrString)
            let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)

            let x: CGFloat
            let yTopDown: CGFloat
            switch item.mode ?? .scroll {
            case .scroll:
                let lane = scrollLane % maxLanes
                scrollLane += 1
                let progress = CGFloat(min(1.0, max(0.0, (mediaTime - item.timeSeconds) / scrollLifespan)))
                let travel = CGFloat(width) + bounds.width
                x = CGFloat(width) - travel * progress
                yTopDown = 18 + CGFloat(lane) * lineHeight
            case .top:
                let lane = topLane % max(2, min(6, maxLanes / 2))
                topLane += 1
                x = max(12, (CGFloat(width) - bounds.width) / 2)
                yTopDown = 18 + CGFloat(lane) * lineHeight
            case .bottom:
                let lane = bottomLane % max(2, min(6, maxLanes / 2))
                bottomLane += 1
                x = max(12, (CGFloat(width) - bounds.width) / 2)
                let bottomMargin = preferences.avoidsSubtitleArea ? CGFloat(height) * 0.14 : 24
                yTopDown = CGFloat(height) - bottomMargin - CGFloat(lane + 1) * lineHeight
            }
            // CGContext origin is bottom-left.
            let yBottomUp = CGFloat(height) - yTopDown - fontSize
            ctx.textPosition = CGPoint(x: x, y: yBottomUp)
            CTLineDraw(line, ctx)
        }
        return ctx.makeImage()
    }

    private static func cgColor(rgb: UInt32, alpha: CGFloat, preserveColor: Bool) -> CGColor {
        guard preserveColor else {
            return CGColor(red: 1, green: 1, blue: 1, alpha: alpha)
        }
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0
        return CGColor(red: r, green: g, blue: b, alpha: alpha)
    }

    private static func pruneOldScreenshots() {
        let dir = FileManager.default.temporaryDirectory
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.creationDateKey],
            options: .skipsHiddenFiles
        ) else { return }
        let shots = urls
            .filter { $0.lastPathComponent.hasPrefix("doki-shot-") && $0.pathExtension == "png" }
            .sorted { lhs, rhs in
                let lDate = (try? lhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let rDate = (try? rhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return lDate > rDate
            }
        for stale in shots.dropFirst(5) {
            try? FileManager.default.removeItem(at: stale)
        }
    }

    private static func savePNG(_ image: CGImage, to url: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }

    private static func generate(_ generator: AVAssetImageGenerator, at time: CMTime) async throws -> CGImage {
        try await withCheckedThrowingContinuation { continuation in
            generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { _, image, _, result, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if result == .succeeded, let image {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(throwing: NSError(domain: "DokiScreenshot", code: 1))
                }
            }
        }
    }
}
