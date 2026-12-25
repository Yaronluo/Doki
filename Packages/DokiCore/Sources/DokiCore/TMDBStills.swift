import Foundation

/// A TMDB `backdrops` entry: a wide, show-level production still used by the
/// subject detail gallery. Episode `still_path` screenshots are deliberately
/// a separate pipeline and never enter this type.
public struct TMDBBackdrop: Sendable, Hashable {
    public let path: String
    public let width: Int
    public let aspectRatio: Double
    public let voteCount: Int
    public let language: String?

    public init(
        path: String,
        width: Int,
        aspectRatio: Double,
        voteCount: Int,
        language: String?
    ) {
        self.path = path
        self.width = width
        self.aspectRatio = aspectRatio
        self.voteCount = voteCount
        let trimmed = language?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.language = trimmed?.isEmpty == false ? trimmed : nil
    }

    /// Gallery rail / grid thumbnail. Matches the detail-still decode ceiling.
    public var thumbnailURL: URL? {
        Self.url(path: path, width: TMDBBackdropPicker.thumbnailWidth)
    }

    /// Large viewer image. Wider than the card but still bounded for TV memory.
    public var viewerURL: URL? {
        Self.url(path: path, width: TMDBBackdropPicker.viewerWidth)
    }

    private static func url(path: String, width: String) -> URL? {
        guard let clean = ArtworkMapParser.imagePath(path) else { return nil }
        return URL(string: "https://image.tmdb.org/t/p/\(width)" + clean)
    }
}

/// Pure selection rules shared by the client and unit tests. The gallery is
/// intentionally only TMDB backdrops: no episode still fallback, no poster
/// cropping, and no invented placeholder entries.
public enum TMDBBackdropPicker {
    public static let thumbnailWidth = "w780"
    public static let viewerWidth = "w1280"
    public static let limit = 24
    /// A gallery card is 16:9. Keep wide assets only; logos and posters are
    /// separate arrays from TMDB and never reach this picker.
    public static let aspectRange = 1.25...2.5
    /// w780 is the thumbnail request size; anything smaller would already be
    /// upscaled in the rail on a 4K TV.
    public static let minimumWidth = 780

    public static func pick(_ entries: [TMDBBackdrop], limit: Int = limit) -> [TMDBBackdrop] {
        guard limit > 0 else { return [] }
        var seen = Set<String>()
        let filtered = entries.filter { entry in
            ArtworkMapParser.imagePath(entry.path) != nil
                && entry.width >= minimumWidth
                && aspectRange.contains(entry.aspectRatio)
                && seen.insert(entry.path).inserted
        }
        return filtered
            .sorted { lhs, rhs in
                // Textless stills first: localized backdrops are often title
                // cards/promo banners rather than scene stills.
                let lhsTextless = lhs.language == nil
                let rhsTextless = rhs.language == nil
                if lhsTextless != rhsTextless { return lhsTextless }
                if lhs.voteCount != rhs.voteCount { return lhs.voteCount > rhs.voteCount }
                if lhs.width != rhs.width { return lhs.width > rhs.width }
                return lhs.path < rhs.path
            }
            .prefix(limit)
            .map { $0 }
    }
}

struct TMDBBackdropResponse: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        let file_path: String
        let width: Int?
        let height: Int?
        let aspect_ratio: Double?
        let vote_count: Int?
        let iso_639_1: String?
    }

    let backdrops: [Entry]
}

extension TMDBBackdrop {
    init?(_ entry: TMDBBackdropResponse.Entry) {
        let width = entry.width ?? 0
        let aspect: Double = {
            if let ratio = entry.aspect_ratio, ratio.isFinite, ratio > 0 { return ratio }
            guard width > 0, let height = entry.height, height > 0 else { return 0 }
            return Double(width) / Double(height)
        }()
        guard aspect > 0 else { return nil }
        self.init(
            path: entry.file_path,
            width: width,
            aspectRatio: aspect,
            voteCount: entry.vote_count ?? 0,
            language: entry.iso_639_1
        )
    }
}
