import AVFoundation
import CoreMedia
import CoreVideo
import DokiCore
import DokiPlayback

/// One silent bounded trial, no AVPlayerViewController, audio-session changes or remote commands.
public enum NativeSourceMediaInspector {
    private static let slots = RequestSlots(limit: 1)

    @MainActor
    public static func inspect(_ resolved: DirectResolvedAsset) async throws -> SourceMediaProbe {
        try await slots.acquire()
        do { let result = try await trial(resolved); await slots.release(); return result }
        catch { await slots.release(); throw error }
    }

    @MainActor
    private static func trial(_ resolved: DirectResolvedAsset) async throws -> SourceMediaProbe {
        let proxy = (resolved.requiresProxy || !resolved.headers.isEmpty)
            ? try MediaProxyServer.start(assetURL: resolved.url, headers: resolved.headers, mediaTypeHint: resolved.mediaType)
            : nil
        let asset = AVURLAsset(url: proxy?.localURL ?? resolved.url,
            options: resolved.userAgent.map { [AVURLAssetHTTPUserAgentKey: $0] })
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 1
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(output)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true; player.volume = 0
        player.automaticallyWaitsToMinimizeStalling = false
        defer { player.pause(); player.replaceCurrentItem(with: nil); asset.cancelLoading(); proxy?.stop() }
        let deadline = Date().addingTimeInterval(20)
        while item.status == .unknown, Date() < deadline {
            try Task.checkCancellation(); try await Task.sleep(for: .milliseconds(100))
        }
        guard item.status == .readyToPlay else { throw DirectServiceError("原生试播未能准备视频。") }
        player.play()
        while Date() < deadline {
            try Task.checkCancellation()
            if item.status == .failed { throw DirectServiceError("原生试播失败。") }
            let mediaTime = player.currentTime()
            if mediaTime.seconds >= 1, item.presentationSize.height > 0,
               output.hasNewPixelBuffer(forItemTime: mediaTime),
               output.copyPixelBuffer(forItemTime: mediaTime, itemTimeForDisplay: nil) != nil {
                var result = resolved.probe ?? .init()
                result.width = Int(item.presentationSize.width); result.height = Int(item.presentationSize.height)
                if let rate = item.accessLog()?.events.last?.indicatedBitrate, rate.isFinite, rate > 0 { result.declaredBitrate = rate }
                if let track = try? await asset.loadTracks(withMediaType: .video).first,
                   let format = try? await track.load(.formatDescriptions).first {
                    let value = CMFormatDescriptionGetMediaSubType(format)
                    result.codecs = String(bytes: [UInt8((value >> 24) & 255),UInt8((value >> 16) & 255),UInt8((value >> 8) & 255),UInt8(value & 255)], encoding: .ascii)
                }
                return result
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw DirectServiceError("限时试播未取得解码视频帧或媒体前进。")
    }
}

public struct NativeSourceMediaInspectorAdapter: SourceMediaInspecting {
    public init() {}
    @MainActor
    public func inspect(_ resolved: DirectResolvedAsset) async throws -> SourceMediaProbe {
        try await NativeSourceMediaInspector.inspect(resolved)
    }
}
