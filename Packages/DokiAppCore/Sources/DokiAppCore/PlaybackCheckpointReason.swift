import Foundation

/// Why a checkpoint was written. Automatic "watched" handling must never be
/// triggered by a seek or by a failure: those positions did not prove that the
/// user actually watched the tail of the episode.
public enum PlaybackCheckpointReason: String, Sendable {
    case periodic
    case watched
    case pause
    case seek
    case switchSource
    case close
    case ended
    case failure
}
