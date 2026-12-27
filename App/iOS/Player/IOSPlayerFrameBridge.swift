#if os(iOS)
import Foundation
import UIKit
import AVFoundation
import CoreImage
import Vision
import DokiAI
import DokiPlayback
import DokiVideoEnhance

/// Bounded in-memory cache of decoded base64 screenshot thumbnails so SwiftUI message rows
/// never decode JPEG data synchronously on the main thread during token streaming.
@MainActor
enum IOSPlayerAttachmentImageCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 24
        return c
    }()

    static func image(for messageID: String, base64Data: String) -> UIImage? {
        let key = messageID as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let data = Data(base64Encoded: base64Data),
              let img = UIImage(data: data) else {
            return nil
        }
        cache.setObject(img, forKey: key)
        return img
    }
}

/// Captures a clean current video frame (without danmaku overlay), compresses it to a
/// bandwidth-friendly 8-bit SDR JPEG for multimodal Vision models (`deepseek-flash` etc.), and
/// provides offline Apple Vision OCR fallback for text-only models.
enum IOSPlayerFrameBridge {
    static let maxLongEdge: CGFloat = 1024
    static let jpegQuality: CGFloat = 0.78

    /// Encodes a `CGImage` into a compact `AIImageAttachment`, optionally running offline
    /// Japanese/Chinese/English Vision OCR when the active model cannot inspect images directly.
    static func prepareAttachment(
        from cgImage: CGImage,
        caption: String,
        needsOCRFallback: Bool
    ) async -> AIImageAttachment? {
        let sdrResized = renderSDRResized(cgImage, maxEdge: maxLongEdge)
        let uiImage = UIImage(cgImage: sdrResized)
        guard let jpegData = uiImage.jpegData(compressionQuality: jpegQuality) else {
            return nil
        }

        let ocrText: String?
        if needsOCRFallback {
            ocrText = await recognizeTextOffline(in: sdrResized)
        } else {
            ocrText = nil
        }

        return AIImageAttachment(
            mimeType: "image/jpeg",
            base64Data: jpegData.base64EncodedString(),
            detail: "high",
            caption: caption,
            ocrFallbackText: ocrText
        )
    }

    /// Encodes a picked `UIImage` (e.g. from the photo library in the full-screen chat) into a
    /// compact `AIImageAttachment`, optionally running offline Vision OCR for text-only models.
    static func prepareAttachment(
        from uiImage: UIImage,
        caption: String? = nil,
        needsOCRFallback: Bool
    ) async -> AIImageAttachment? {
        let longest = max(uiImage.size.width, uiImage.size.height)
        guard longest > 0 else { return nil }
        let scale = longest > maxLongEdge ? (maxLongEdge / longest) : 1.0
        let newSize = CGSize(
            width: max(1, floor(uiImage.size.width * scale)),
            height: max(1, floor(uiImage.size.height * scale))
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        let rendered = renderer.image { _ in
            uiImage.draw(in: CGRect(origin: .zero, size: newSize))
        }
        guard let jpegData = rendered.jpegData(compressionQuality: jpegQuality) else {
            return nil
        }
        let ocrText: String?
        if needsOCRFallback, let cg = rendered.cgImage {
            ocrText = await recognizeTextOffline(in: cg)
        } else {
            ocrText = nil
        }
        return AIImageAttachment(
            mimeType: "image/jpeg",
            base64Data: jpegData.base64EncodedString(),
            detail: "high",
            caption: caption,
            ocrFallbackText: ocrText
        )
    }

    /// Captures a clean video frame from the active `AVPlayer` (preferring an already
    /// captured live Metal/video frame when provided, then retrying the shared `AVPlayerItemVideoOutput`
    /// for HLS streams before falling back to `AVAssetImageGenerator`).
    @MainActor
    static func captureCurrentFrame(
        player: AVPlayer,
        liveFrame: CGImage?
    ) async -> CGImage? {
        if let liveFrame {
            return liveFrame
        }
        guard let item = player.currentItem else { return nil }
        let currentTime = item.currentTime()

        // Try live video output on demand (supports HLS .m3u8 even when AVAssetImageGenerator fails),
        // then detach if temporary so idle native playback never keeps an attached Metal output.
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
        let candidateOffsets: [Double] = [0, -0.05, 0.05]
        let ciContext = CIContext(options: [.cacheIntermediates: false])
        let maxAttempts = acquired.created ? 4 : 1
        for attempt in 0..<maxAttempts {
            let sampleTime = item.currentTime()
            if sampleTime.isValid, !sampleTime.isIndefinite {
                for delta in candidateOffsets {
                    let t = CMTimeAdd(sampleTime, CMTime(seconds: delta, preferredTimescale: 600))
                    if let buffer = output.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) {
                        var ci = CIImage(cvPixelBuffer: buffer)
                        if let track = try? await item.asset.loadTracks(withMediaType: .video).first,
                           let transform = try? await track.load(.preferredTransform),
                           !transform.isIdentity {
                            ci = ci.transformed(by: transform)
                        }
                        if let cg = ciContext.createCGImage(ci, from: ci.extent) {
                            return cg
                        }
                    }
                }
            }
            if attempt + 1 < maxAttempts {
                try? await Task.sleep(for: .milliseconds(30))
            }
        }

        let asset = item.asset
        return await Task.detached(priority: .userInitiated) {
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxLongEdge, height: maxLongEdge)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
            return try? await generator.image(at: currentTime).image
        }.value
    }

    /// Always renders through an explicit 8-bit SDR sRGB format so 10-bit HDR/EDR frames
    /// from `AVPlayerItemVideoOutput` or Metal enhancement encode cleanly as standard JPEG.
    private static func renderSDRResized(_ cgImage: CGImage, maxEdge: CGFloat) -> CGImage {
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let longest = max(width, height)
        guard longest > 0 else { return cgImage }
        let scale = longest > maxEdge ? (maxEdge / longest) : 1.0
        let newSize = CGSize(width: max(1, floor(width * scale)), height: max(1, floor(height * scale)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        let rendered = renderer.image { _ in
            UIImage(cgImage: cgImage).draw(in: CGRect(origin: .zero, size: newSize))
        }
        return rendered.cgImage ?? cgImage
    }

    /// Offline Apple Vision OCR supporting Japanese, Simplified Chinese, and English.
    private static func recognizeTextOffline(in cgImage: CGImage) async -> String? {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["ja-JP", "zh-Hans", "en-US"]
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
                let lines = (request.results ?? [])
                    .compactMap { $0.topCandidates(1).first?.string }
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                let joined = lines.prefix(20).joined(separator: "\n")
                return joined.isEmpty ? nil : joined
            } catch {
                return nil
            }
        }.value
    }
}
#endif
