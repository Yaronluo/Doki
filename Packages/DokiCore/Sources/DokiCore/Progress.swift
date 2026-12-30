import Foundation

public enum PlaybackProgressPolicy {
    public static func clampedPosition(_ position: Double, duration: Double) -> Double {
        guard position.isFinite, duration.isFinite, duration > 0 else { return 0 }
        return min(max(position, 0), duration)
    }

    public static func fraction(position: Double, duration: Double) -> Double {
        guard duration.isFinite, duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    /// A resume is suppressed only when the position is within a few seconds of
    /// the real end of this media. Watching 90% of a 24 minute episode must not
    /// throw the remaining position away when the user pauses there.
    public static let nearEndThresholdSeconds: Double = 5

    /// True when resuming here would immediately reach the end. This is the
    /// only policy that clears the resume position; watched state is separate.
    public static func isNearEnd(position: Double, duration: Double) -> Bool {
        guard position.isFinite, duration.isFinite, duration > 0, position > 0 else { return false }
        return duration - position <= nearEndThresholdSeconds
    }

    /// Minimum playback position required before an episode counts as actively
    /// started in Continue Watching. Prevents accidental taps, source probes,
    /// or 2-second auto-next transitions from polluting the shelf with an empty
    /// progress bar and misleading full-episode remaining copy.
    /// Regular 24-minute TV episodes require 30s; short clips require 5% (min 1s).
    public static let meaningfulResumeMinimumSeconds: Double = 30
    public static let meaningfulResumeFraction: Double = 0.05

    public static func isMeaningfulResume(position: Double, duration: Double) -> Bool {
        guard position.isFinite, position > 0 else { return false }
        guard duration.isFinite, duration > 0 else {
            return position >= meaningfulResumeMinimumSeconds
        }
        let threshold = min(meaningfulResumeMinimumSeconds, duration * meaningfulResumeFraction)
        return position >= max(1, threshold)
    }

    /// Continuity completion threshold used to advance Continue Watching to the
    /// next episode (distinct from `isNearEnd = 5s` which controls in-episode
    /// resume reset, and distinct from Bangumi auto-watch upload).
    /// Covers typical 90s ED + 15s preview across shorts, 24m TV, 48m OVA, and
    /// 2h movies (`max(90%, duration - 180s)`).
    public static let continuityCompletionFraction: Double = 0.90
    public static let continuityCompletionMaxTailSeconds: Double = 180

    public static func isCompletedForContinuity(position: Double, duration: Double) -> Bool {
        guard position.isFinite, duration.isFinite, duration > 0, position > 0 else { return false }
        if isNearEnd(position: position, duration: duration) { return true }
        guard isMeaningfulResume(position: position, duration: duration) else { return false }
        let threshold = max(duration * continuityCompletionFraction, duration - continuityCompletionMaxTailSeconds)
        return position >= threshold
    }

    /// Auto-watch state, kept separate from resume suppression. A clip counts
    /// once playback reaches the later of `thresholdPercent`% and 100 seconds
    /// before the end. Passing `thresholdPercent <= 0` disables auto-watching.
    public static func isWatched(position: Double, duration: Double, thresholdPercent: Int = 90) -> Bool {
        guard thresholdPercent > 0 else { return false }
        guard position.isFinite, duration.isFinite, duration > 0, position > 0 else { return false }
        let ratio = min(max(Double(thresholdPercent) / 100.0, 0.5), 0.99)
        let threshold = max(duration * ratio, duration - 100)
        return position >= threshold
    }

    /// Backwards-compatible name for resume suppression. Watched state is
    /// `isWatched`; callers that mean "hide from continue watching" should use
    /// `isNearEnd` explicitly.
    public static func isFinished(position: Double, duration: Double) -> Bool {
        isNearEnd(position: position, duration: duration)
    }

    /// Opening an almost-finished episode starts from the beginning. Otherwise
    /// a deliberate rewind is preserved even when it is smaller than an earlier
    /// position.
    public static func resumePosition(position: Double, duration: Double) -> Double {
        guard position.isFinite, duration.isFinite, duration > 0 else { return 0 }
        if isNearEnd(position: position, duration: duration) { return 0 }
        return clampedPosition(position, duration: duration)
    }

    public static func displayTime(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "00:00" }
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }
}

public struct PlaybackPosition: Codable, Hashable, Sendable {
    public let subjectID: String
    public let episodeID: String
    public let positionSeconds: Double
    public let durationSeconds: Double
    public let updatedAt: Date
    public let sourceID: String?

    // Presentation metadata snapshot. Bangumi catalog entries and episode lists
    // are derived caches and can be evicted; the history row must still render
    // after a cache clear or a cold restart. All fields are optional so old
    // stored books remain decodable.
    public let subjectTitle: String?
    public let episodeTitle: String?
    public let episodeNumber: Int?
    public let episodeSort: Double?
    public let posterURL: URL?
    public let bgmSubjectID: Int?
    public let bgmEpisodeID: Int?

    public init(
        subjectID: String,
        episodeID: String,
        positionSeconds: Double,
        durationSeconds: Double,
        updatedAt: Date = .now,
        sourceID: String? = nil,
        subjectTitle: String? = nil,
        episodeTitle: String? = nil,
        episodeNumber: Int? = nil,
        episodeSort: Double? = nil,
        posterURL: URL? = nil,
        bgmSubjectID: Int? = nil,
        bgmEpisodeID: Int? = nil
    ) {
        self.subjectID = subjectID
        self.episodeID = episodeID
        self.positionSeconds = PlaybackProgressPolicy.clampedPosition(
            positionSeconds,
            duration: durationSeconds
        )
        self.durationSeconds = durationSeconds
        self.updatedAt = updatedAt
        self.sourceID = sourceID
        self.subjectTitle = subjectTitle
        self.episodeTitle = episodeTitle
        self.episodeNumber = episodeNumber
        self.episodeSort = episodeSort
        self.posterURL = posterURL
        self.bgmSubjectID = bgmSubjectID
        self.bgmEpisodeID = bgmEpisodeID
    }

    public var fraction: Double {
        PlaybackProgressPolicy.fraction(
            position: positionSeconds,
            duration: durationSeconds
        )
    }

    public var isNearEnd: Bool {
        PlaybackProgressPolicy.isNearEnd(
            position: positionSeconds,
            duration: durationSeconds
        )
    }

    public var isMeaningfulResume: Bool {
        PlaybackProgressPolicy.isMeaningfulResume(
            position: positionSeconds,
            duration: durationSeconds
        )
    }

    public var isCompletedForContinuity: Bool {
        PlaybackProgressPolicy.isCompletedForContinuity(
            position: positionSeconds,
            duration: durationSeconds
        )
    }

    public var isWatched: Bool {
        PlaybackProgressPolicy.isWatched(
            position: positionSeconds,
            duration: durationSeconds
        )
    }

    /// Resume suppression. Kept for call sites that still describe the old
    /// "finished" flag; new UI should use `isNearEnd` or `isWatched` explicitly.
    public var isFinished: Bool { isNearEnd }
}

/// A tiny, deterministic local journal. It is intentionally not the Hub sync
/// model: this book has no epoch or event sequence and is only persisted by the
/// TV demo shell.
public struct ProgressBook: Codable, Hashable, Sendable {
    public private(set) var positions: [String: PlaybackPosition]
    private var latestBySubject: [String: PlaybackPosition] = [:]

    private enum CodingKeys: String, CodingKey {
        case positions
    }

    public init(positions: [String: PlaybackPosition] = [:]) {
        self.positions = positions
        rebuildSubjectIndex()
    }

    public init(_ entries: [PlaybackPosition]) {
        var values: [String: PlaybackPosition] = [:]
        values.reserveCapacity(entries.count)
        for entry in entries {
            if let existing = values[entry.episodeID], existing.updatedAt > entry.updatedAt {
                continue
            }
            values[entry.episodeID] = entry
        }
        self.positions = values
        rebuildSubjectIndex()
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.positions = try container.decode([String: PlaybackPosition].self, forKey: .positions)
        rebuildSubjectIndex()
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(positions, forKey: .positions)
    }

    public static func == (lhs: ProgressBook, rhs: ProgressBook) -> Bool {
        lhs.positions == rhs.positions
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(positions)
    }

    private mutating func rebuildSubjectIndex() {
        var index: [String: PlaybackPosition] = [:]
        for entry in positions.values {
            if let existing = index[entry.subjectID], existing.updatedAt >= entry.updatedAt {
                continue
            }
            index[entry.subjectID] = entry
        }
        latestBySubject = index
    }

    private mutating func updateSubjectIndex(inserted entry: PlaybackPosition) {
        if let existing = latestBySubject[entry.subjectID],
           existing.episodeID != entry.episodeID,
           existing.updatedAt > entry.updatedAt {
            return
        }
        if let existing = latestBySubject[entry.subjectID],
           existing.episodeID == entry.episodeID,
           entry.updatedAt < existing.updatedAt {
            // Re-scan only for this subject if its latest entry moved backward in time.
            recomputeSubjectLatest(entry.subjectID)
            return
        }
        latestBySubject[entry.subjectID] = entry
    }

    private mutating func recomputeSubjectLatest(_ subjectID: String) {
        var best: PlaybackPosition?
        for entry in positions.values where entry.subjectID == subjectID {
            if let current = best, current.updatedAt >= entry.updatedAt { continue }
            best = entry
        }
        if let best {
            latestBySubject[subjectID] = best
        } else {
            latestBySubject.removeValue(forKey: subjectID)
        }
    }

    public func position(for episodeID: String) -> PlaybackPosition? {
        positions[episodeID]
    }

    public func latestPosition(forSubject subjectID: String) -> PlaybackPosition? {
        latestBySubject[subjectID]
    }

    public mutating func record(
        subjectID: String,
        episodeID: String,
        positionSeconds: Double,
        durationSeconds: Double,
        sourceID: String? = nil,
        at date: Date = .now,
        subjectTitle: String? = nil,
        episodeTitle: String? = nil,
        episodeNumber: Int? = nil,
        episodeSort: Double? = nil,
        posterURL: URL? = nil,
        bgmSubjectID: Int? = nil,
        bgmEpisodeID: Int? = nil
    ) {
        guard durationSeconds.isFinite, durationSeconds > 0 else { return }
        let previous = positions[episodeID]
        let entry = PlaybackPosition(
            subjectID: subjectID,
            episodeID: episodeID,
            positionSeconds: positionSeconds,
            durationSeconds: durationSeconds,
            updatedAt: date,
            sourceID: sourceID,
            subjectTitle: subjectTitle ?? previous?.subjectTitle,
            episodeTitle: episodeTitle ?? previous?.episodeTitle,
            episodeNumber: episodeNumber ?? previous?.episodeNumber,
            episodeSort: episodeSort ?? previous?.episodeSort,
            posterURL: posterURL ?? previous?.posterURL,
            bgmSubjectID: bgmSubjectID ?? previous?.bgmSubjectID,
            bgmEpisodeID: bgmEpisodeID ?? previous?.bgmEpisodeID
        )
        positions[episodeID] = entry
        if let previous, previous.subjectID != entry.subjectID {
            recomputeSubjectLatest(previous.subjectID)
        }
        updateSubjectIndex(inserted: entry)
        if positions.count > 2000 { prune(limit: 2000) }
    }

    public mutating func clear(episodeID: String) {
        guard let removed = positions.removeValue(forKey: episodeID) else { return }
        if latestBySubject[removed.subjectID]?.episodeID == episodeID {
            recomputeSubjectLatest(removed.subjectID)
        }
    }

    mutating func setRawEntry(_ entry: PlaybackPosition) {
        let previous = positions[entry.episodeID]
        positions[entry.episodeID] = entry
        if let previous, previous.subjectID != entry.subjectID {
            recomputeSubjectLatest(previous.subjectID)
        }
        updateSubjectIndex(inserted: entry)
    }

    public mutating func clearAll() {
        positions = [:]
        latestBySubject = [:]
    }

    public var isEmpty: Bool { positions.isEmpty }

    /// Merge another book without letting an older checkpoint overwrite a
    /// newer one. Used by account scope migration and by tests.
    public mutating func merge(_ other: ProgressBook) {
        var changed = false
        for (episodeID, entry) in other.positions {
            if let existing = positions[episodeID], existing.updatedAt >= entry.updatedAt {
                continue
            }
            positions[episodeID] = entry
            changed = true
        }
        if changed { rebuildSubjectIndex() }
    }

    /// Keep the book bounded. The newest entries win; when trimming, preserve
    /// at least the latest entry of every subject so a long-running show does
    /// not lose its resume point just because many one-off episodes are newer.
    public mutating func prune(limit: Int = 2000) {
        guard limit > 0, positions.count > limit else { return }
        let ordered = positions.values.sorted { $0.updatedAt > $1.updatedAt }
        // Keep the latest entry of every subject first, then fill by recency.
        // A user with more subjects than the limit keeps at least one row per
        // show; the limit mainly bounds episodes within those shows.
        var kept: [String: PlaybackPosition] = [:]
        var newestPerSubject = Set<String>()
        for entry in ordered where newestPerSubject.insert(entry.subjectID).inserted {
            kept[entry.episodeID] = entry
        }
        for entry in ordered where kept.count < limit {
            if kept[entry.episodeID] == nil { kept[entry.episodeID] = entry }
        }
        positions = kept
        rebuildSubjectIndex()
    }

    public var recent: [PlaybackPosition] {
        positions.values.sorted { $0.updatedAt > $1.updatedAt }
    }
}
