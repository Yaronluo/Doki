import AVFoundation
import CoreGraphics
import Foundation
import Observation
import DokiPlayback

/// A-B segment loop state for rewatching animation cuts / dialogue lines.
public struct ABLoopState: Equatable, Sendable {
    public var pointA: Double?
    public var pointB: Double?

    public init(pointA: Double? = nil, pointB: Double? = nil) {
        self.pointA = pointA
        self.pointB = pointB
    }

    public var isActive: Bool {
        guard let a = pointA, let b = pointB else { return false }
        return b - a >= 0.5
    }

    public mutating func setA(_ seconds: Double) {
        let clamped = max(0, seconds)
        pointA = clamped
        if let b = pointB, b <= clamped + 0.5 {
            pointB = nil
        }
    }

    public mutating func setB(_ seconds: Double) {
        let clamped = max(0, seconds)
        guard let a = pointA else {
            pointA = max(0, clamped - 5)
            pointB = clamped
            return
        }
        if clamped > a + 0.5 {
            pointB = clamped
        }
    }

    public mutating func clear() {
        pointA = nil
        pointB = nil
    }

    public var badgeText: String? {
        if let a = pointA, let b = pointB {
            return "A-B \(formatClock(a))–\(formatClock(b))"
        }
        if let a = pointA {
            return "A 点 \(formatClock(a))"
        }
        return nil
    }

    private func formatClock(_ s: Double) -> String {
        let total = Int(max(0, s.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Manages sleep timer countdown + smooth quadratic volume fade-out before pausing playback.
@MainActor
@Observable
public final class SleepTimerController {
    public private(set) var option: SleepTimerOption = .off
    public private(set) var remainingSeconds: TimeInterval?
    public private(set) var isFadingVolume: Bool = false
    public private(set) var didFirePauseNotification: Int = 0

    @ObservationIgnored private var deadline: Date?
    @ObservationIgnored private var savedBaseVolume: Float?

    public init() {}

    public var isActive: Bool { option != .off }

    public var statusBadge: String? {
        switch option {
        case .off:
            return nil
        case .endOfEpisode:
            return "播完本集暂停"
        case .minutes:
            guard let rem = remainingSeconds else { return option.compactTitle }
            return "定时 \(SleepTimerFadeCalculator.formatRemaining(rem))"
        }
    }

    public func configure(_ next: SleepTimerOption, player: AVPlayer) {
        restoreVolumeIfNeeded(on: player)
        option = next
        if let duration = next.durationSeconds {
            deadline = Date().addingTimeInterval(duration)
            remainingSeconds = duration
            savedBaseVolume = player.volume
        } else {
            deadline = nil
            remainingSeconds = nil
            savedBaseVolume = (next == .endOfEpisode) ? player.volume : nil
        }
        isFadingVolume = false
    }

    public func cancel(player: AVPlayer) {
        restoreVolumeIfNeeded(on: player)
        option = .off
        deadline = nil
        remainingSeconds = nil
        savedBaseVolume = nil
        isFadingVolume = false
    }

    /// Called by `PlayerViewModel` ticker every ~250ms while active.
    public func tick(player: AVPlayer, isPlaying: Bool, phase: PlaybackPhase) {
        guard option != .off else { return }

        if case .minutes = option, let deadline {
            let rem = deadline.timeIntervalSinceNow
            remainingSeconds = max(0, rem)

            if rem <= SleepTimerFadeCalculator.defaultFadeDurationSeconds && rem > 0 && isPlaying {
                if savedBaseVolume == nil {
                    savedBaseVolume = player.volume
                }
                let mult = SleepTimerFadeCalculator.volumeMultiplier(remainingSeconds: rem)
                player.volume = (savedBaseVolume ?? 1.0) * mult
                isFadingVolume = true
            }

            if rem <= 0 {
                player.pause()
                restoreVolumeIfNeeded(on: player)
                option = .off
                self.deadline = nil
                self.remainingSeconds = nil
                self.isFadingVolume = false
                didFirePauseNotification += 1
            }
        } else if option == .endOfEpisode, phase == .ended {
            restoreVolumeIfNeeded(on: player)
            option = .off
            self.deadline = nil
            self.remainingSeconds = nil
            self.isFadingVolume = false
            didFirePauseNotification += 1
        }
    }

    public func restoreVolumeIfNeeded(on player: AVPlayer) {
        if isFadingVolume, let base = savedBaseVolume {
            player.volume = base
        }
        isFadingVolume = false
    }
}

/// Throttled, quantized, LRU-cached `AVAssetImageGenerator` scrub thumbnail controller
/// for hover/drag seek preview on macOS and iOS.
@MainActor
@Observable
public final class PlaybackScrubPreviewController {
    public private(set) var previewImage: CGImage?
    public private(set) var previewTime: Double?
    public private(set) var isUnsupportedForCurrentAsset = false

    @ObservationIgnored private var generator: AVAssetImageGenerator?
    @ObservationIgnored private var currentAssetID: ObjectIdentifier?
    @ObservationIgnored private var bucketStepSeconds: Double = 2.0
    @ObservationIgnored private var cache: [Int: CGImage] = [:]
    @ObservationIgnored private var cacheOrder: [Int] = []
    @ObservationIgnored private var activeTask: Task<Void, Never>?
    @ObservationIgnored private var activeBucket: Int?
    @ObservationIgnored private var generation = UUID()
    private static let maxCachedFrames = 36

    public init() {}

    public func attach(asset: AVAsset?, duration: Double, isLive: Bool = false) {
        let nextID = asset.map(ObjectIdentifier.init)
        if nextID == currentAssetID {
            bucketStepSeconds = Self.bucketSize(for: duration)
            return
        }
        detach()
        currentAssetID = nextID
        bucketStepSeconds = Self.bucketSize(for: duration)
        guard let asset, !isLive, duration.isFinite, duration > 2 else {
            isUnsupportedForCurrentAsset = true
            return
        }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 320, height: 180)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 1.0, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 1.0, preferredTimescale: 600)
        generator = gen
        isUnsupportedForCurrentAsset = false
    }

    public func requestPreview(at seconds: Double) {
        guard !isUnsupportedForCurrentAsset, let generator, seconds.isFinite else {
            previewImage = nil
            previewTime = seconds.isFinite ? seconds : nil
            return
        }
        let clamped = max(0, seconds)
        previewTime = clamped
        let bucket = Int((clamped / bucketStepSeconds).rounded())
        if let cached = cache[bucket] {
            previewImage = cached
            return
        }
        if activeBucket == bucket { return }
        activeBucket = bucket
        activeTask?.cancel()
        let token = generation
        let targetTime = CMTime(seconds: Double(bucket) * bucketStepSeconds, preferredTimescale: 600)
        activeTask = Task { @MainActor [weak self] in
            // Light 60ms debounce prevents flooding AVAssetImageGenerator during rapid mouse sweeps.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, let self, self.generation == token else { return }
            let image: CGImage? = try? await Self.generateCGImage(generator: generator, at: targetTime)
            guard !Task.isCancelled, self.generation == token else { return }
            if self.activeBucket == bucket { self.activeBucket = nil }
            if let image {
                self.storeCached(image, for: bucket)
                if self.previewTime.map({ Int(($0 / self.bucketStepSeconds).rounded()) == bucket }) == true {
                    self.previewImage = image
                }
            } else if self.cache.isEmpty {
                // Streams that reject out-of-band image generation fail fast once instead of spamming requests.
                self.isUnsupportedForCurrentAsset = true
            }
        }
    }

    public func clearCurrentPreview() {
        activeTask?.cancel()
        activeTask = nil
        activeBucket = nil
        previewImage = nil
        previewTime = nil
    }

    public func detach() {
        generation = UUID()
        clearCurrentPreview()
        generator?.cancelAllCGImageGeneration()
        generator = nil
        currentAssetID = nil
        cache.removeAll()
        cacheOrder.removeAll()
        isUnsupportedForCurrentAsset = false
    }

    private func storeCached(_ image: CGImage, for bucket: Int) {
        cache[bucket] = image
        cacheOrder.removeAll { $0 == bucket }
        cacheOrder.append(bucket)
        if cacheOrder.count > Self.maxCachedFrames {
            let evicted = cacheOrder.removeFirst()
            cache.removeValue(forKey: evicted)
        }
    }

    private static func bucketSize(for duration: Double) -> Double {
        if duration <= 300 { return 2.0 }
        if duration <= 1800 { return 4.0 }
        return 8.0
    }

    private static func generateCGImage(generator: AVAssetImageGenerator, at time: CMTime) async throws -> CGImage {
        try await withCheckedThrowingContinuation { continuation in
            generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { _, cgImage, _, result, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if result == .succeeded, let cgImage {
                    continuation.resume(returning: cgImage)
                } else {
                    continuation.resume(throwing: NSError(domain: "DokiScrubPreview", code: 1))
                }
            }
        }
    }
}
