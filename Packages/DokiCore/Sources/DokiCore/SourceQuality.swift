import Foundation

public enum SourceAttemptStage: String, Codable, Sendable {
    case search, episodes, resolution, probe
}

/// Metadata from a bounded sample. Manifest declarations are not measured picture quality.
public struct SourceMediaProbe: Codable, Sendable, Equatable {
    public var width: Int?
    public var height: Int?
    public var declaredBitrate: Double?
    public var codecs: String?
    public var sampledBytes: Int
    public var elapsedSeconds: Double
    public var contentLength: Int64? = nil
    public var disguisedTS: Bool? = nil
    public var mediaHost: String? = nil
    public var sampleBytesPerSecond: Double? = nil
    public init(width: Int? = nil, height: Int? = nil, declaredBitrate: Double? = nil, codecs: String? = nil,
                sampledBytes: Int = 0, elapsedSeconds: Double = 0,
                contentLength: Int64? = nil, disguisedTS: Bool? = nil, mediaHost: String? = nil,
                sampleBytesPerSecond: Double? = nil) {
        self.width = width; self.height = height; self.declaredBitrate = declaredBitrate; self.codecs = codecs
        self.sampledBytes = sampledBytes; self.elapsedSeconds = elapsedSeconds
        self.contentLength = contentLength; self.disguisedTS = disguisedTS; self.mediaHost = mediaHost
        self.sampleBytesPerSecond = sampleBytesPerSecond
    }
}

/// An HLS playlist already fetched during `OnlineSourceClient.probe(_:)` so
/// playback startup can skip re-fetching the exact same manifest within a short
/// freshness window.
public struct PreloadedHLSPlaylist: Sendable, Equatable {
    public let url: URL
    public let finalURL: URL
    public let text: String
    public let fetchedAt: Date

    public init(url: URL, finalURL: URL, text: String, fetchedAt: Date = .now) {
        self.url = url
        self.finalURL = finalURL
        self.text = text
        self.fetchedAt = fetchedAt
    }
}

/// Cumulative observations for one AVPlayer item; no URLs, cookies or credentials.
public struct SourcePlaybackReport: Sendable {
    public var sessionID: UUID
    public var startupSeconds: Double?
    public var playedSeconds: Double
    public var stalls: Int
    public var stalledSeconds: Double
    public var width: Int
    public var height: Int
    public var observedBitrate: Double?
    public var failureStage: String?
    public var isFinal: Bool
    public init(sessionID: UUID, startupSeconds: Double? = nil, playedSeconds: Double = 0, stalls: Int = 0,
                stalledSeconds: Double = 0, width: Int = 0, height: Int = 0, observedBitrate: Double? = nil,
                failureStage: String? = nil, isFinal: Bool = false) {
        self.sessionID = sessionID; self.startupSeconds = startupSeconds; self.playedSeconds = playedSeconds
        self.stalls = stalls; self.stalledSeconds = stalledSeconds; self.width = width; self.height = height
        self.observedBitrate = observedBitrate; self.failureStage = failureStage; self.isFinal = isFinal
    }
}
