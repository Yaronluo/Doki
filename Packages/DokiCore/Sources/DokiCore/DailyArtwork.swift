import Foundation

public enum ArtworkOrientation: Sendable {
    case poster, backdrop
    public func accepts(width: Double, height: Double) -> Bool {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return false }
        let ratio = width / height
        switch self {
        case .poster: return width >= 150 && height >= 200 && (0.45...0.9).contains(ratio)
        case .backdrop: return width >= 400 && height >= 225 && (1.3...2.8).contains(ratio)
        }
    }
}

/// Only issued after both images have actually decoded and passed orientation
/// checks. URL identity prevents an old proof from blessing a replacement.
public struct DailyArtworkProof: Codable, Sendable {
    public let poster: URL
    public let backdrop: URL
    public let verifiedAt: Date
    public init(poster: URL, backdrop: URL, verifiedAt: Date) {
        self.poster = poster; self.backdrop = backdrop; self.verifiedAt = verifiedAt
    }
    public func matches(_ subject: Subject) -> Bool {
        subject.posterURL == poster && subject.backdropURL == backdrop && poster != backdrop
    }
}
