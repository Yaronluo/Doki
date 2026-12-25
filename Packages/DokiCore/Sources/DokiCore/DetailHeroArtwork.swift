import Foundation

/// The season a detail page's hero artwork belongs to. A `nil` season means
/// "the show as a whole"; `.none` means the subject has no usable TMDB work.
public enum DetailHeroSeasonIdentity: Sendable, Equatable {
    case movie
    case season(Int)
    case show
    case none

    public var season: Int? {
        if case let .season(number) = self { return number }
        return nil
    }
}

public enum DetailHeroImageKind: String, Sendable, Equatable, Codable {
    case seasonPoster
    case showPoster
    case moviePoster
    case backdrop
    case bangumiPoster
}

/// A resolved image candidate plus the two renditions the UI needs. `preview`
/// is small enough for a first paint; `full` is the best quality the source
/// offers for the target platform (TMDB `original` for wide artwork, `w1280`
/// for a 2:3 poster).
public struct DetailHeroImage: Sendable, Hashable {
    public let previewURL: URL
    public let fullURL: URL
    public let kind: DetailHeroImageKind
    public let width: Int
    public let height: Int
    public let voteCount: Int
    public let voteAverage: Double
    public let isTextless: Bool

    public init(
        previewURL: URL,
        fullURL: URL,
        kind: DetailHeroImageKind,
        width: Int,
        height: Int,
        voteCount: Int,
        voteAverage: Double,
        isTextless: Bool
    ) {
        self.previewURL = previewURL
        self.fullURL = fullURL
        self.kind = kind
        self.width = max(0, width)
        self.height = max(0, height)
        self.voteCount = max(0, voteCount)
        self.voteAverage = voteAverage.isFinite ? voteAverage : 0
        self.isTextless = isTextless
    }

    public var aspectRatio: Double {
        guard height > 0 else { return 0 }
        return Double(width) / Double(height)
    }

    public var isWide: Bool { width >= height || kind == .backdrop }

    /// A TMDB image path (`/abc.jpg`) is expanded into a preview and a full
    /// rendition. Wide artwork uses `w1280` → `original`; posters use
    /// `w780` → `w1280`, which is already sharp for a 402pt @3x iPhone hero
    /// and a 244pt @2x Mac sidebar.
    public static func tmdb(
        path: String,
        kind: DetailHeroImageKind,
        width: Int,
        height: Int,
        voteCount: Int,
        voteAverage: Double,
        language: String?
    ) -> DetailHeroImage? {
        guard let clean = ArtworkMapParser.imagePath(path) else { return nil }
        let wide = kind == .backdrop || width >= height
        let previewSize = wide ? "w1280" : "w780"
        let fullSize = wide ? "original" : "w1280"
        guard let preview = URL(string: "https://image.tmdb.org/t/p/\(previewSize)" + clean),
              let full = URL(string: "https://image.tmdb.org/t/p/\(fullSize)" + clean) else { return nil }
        let trimmedLanguage = language?.trimmingCharacters(in: .whitespacesAndNewlines)
        return DetailHeroImage(
            previewURL: preview,
            fullURL: full,
            kind: kind,
            width: width,
            height: height,
            voteCount: voteCount,
            voteAverage: voteAverage,
            isTextless: trimmedLanguage?.isEmpty != false
        )
    }

    /// The final Bangumi cover fallback. It is a printed cover, so the UI must
    /// not present it as a crisp full-bleed hero next to an art title.
    public static func bangumi(preview: URL, full: URL) -> DetailHeroImage {
        DetailHeroImage(
            previewURL: preview,
            fullURL: full,
            kind: .bangumiPoster,
            width: 0,
            height: 0,
            voteCount: 0,
            voteAverage: 0,
            isTextless: false
        )
    }
}

public struct DetailHeroCandidates: Sendable, Equatable {
    public var seasonPosters: [DetailHeroImage]
    public var showPosters: [DetailHeroImage]
    public var moviePosters: [DetailHeroImage]
    public var backdrops: [DetailHeroImage]

    public init(
        seasonPosters: [DetailHeroImage] = [],
        showPosters: [DetailHeroImage] = [],
        moviePosters: [DetailHeroImage] = [],
        backdrops: [DetailHeroImage] = []
    ) {
        self.seasonPosters = seasonPosters
        self.showPosters = showPosters
        self.moviePosters = moviePosters
        self.backdrops = backdrops
    }

    public static let empty = DetailHeroCandidates()
}

public struct DetailHeroArtwork: Sendable, Equatable {
    public static let currentVersion = 2

    public let portrait: DetailHeroImage?
    public let wide: DetailHeroImage?
    public let identity: DetailHeroSeasonIdentity
    public let version: Int

    public init(
        portrait: DetailHeroImage?,
        wide: DetailHeroImage?,
        identity: DetailHeroSeasonIdentity,
        version: Int = DetailHeroArtwork.currentVersion
    ) {
        self.portrait = portrait
        self.wide = wide
        self.identity = identity
        self.version = version
    }

    public var season: Int? { identity.season }
    public var portraitIsTextless: Bool { portrait?.isTextless ?? false }
    /// No official 16:9 backdrop was found; the UI should build a poster-led
    /// stage from `portrait` rather than stretching the poster into a banner.
    public var usesPosterLedWide: Bool { wide == nil && portrait != nil }
}

/// What a wide-artwork surface may paint right now.
///
/// `resolving` is a deliberate placeholder state: a retryable failure and a
/// still-running request both land here, so the UI keeps the poster crop
/// instead of flashing the public map's different backdrop. `mapFallback` is
/// only used after a completed resolution confirmed there is no usable TMDB
/// wide image.
public enum WideArtworkState: Sendable, Equatable {
    case resolving
    case ready(DetailHeroImage)
    case mapFallback(URL)
    case unavailable

    public var image: DetailHeroImage? {
        if case let .ready(image) = self { return image }
        return nil
    }

    /// The rendition a card, hero, preview, or handoff should paint.
    public var previewURL: URL? {
        switch self {
        case let .ready(image): return image.previewURL
        case let .mapFallback(url): return url
        case .resolving, .unavailable: return nil
        }
    }

    /// The rendition a detail page should load.
    public var fullURL: URL? {
        switch self {
        case let .ready(image): return image.fullURL
        case let .mapFallback(url): return url
        case .resolving, .unavailable: return nil
        }
    }

    public var isResolving: Bool {
        if case .resolving = self { return true }
        return false
    }

    public var isMapFallback: Bool {
        if case .mapFallback = self { return true }
        return false
    }
}

public enum DetailHeroArtworkResolver {
    /// The public map's explicit season reference wins. Otherwise a mapping
    /// whose episodes all belong to one TMDB season is usable; a mapping that
    /// spans seasons keeps the show-level artwork instead of guessing a
    /// wrong season.
    public static func seasonIdentity(for mapping: MappedArtwork?) -> DetailHeroSeasonIdentity {
        guard let mapping else { return .none }
        if mapping.mediaType == "movie" || mapping.mediaType == "collection" {
            return .movie
        }
        guard mapping.mediaType == "tv" else { return .none }

        if mapping.stillReferences.count == 1 {
            let parts = mapping.stillReferences[0].split(separator: "/")
            if parts.count == 4, parts[0] == "tv", parts[2] == "season",
               let season = Int(parts[3]), season > 0 {
                return .season(season)
            }
        }
        guard mapping.stillReferences.count <= 1,
              let text = mapping.episodeMapping, !text.isEmpty else {
            return .show
        }
        let info = mappedSeasonInfo(in: text)
        if info.seasons.count == 1, let season = info.seasons.first {
            return .season(season)
        }
        return .show
    }

    /// The first episode number in the mapped season. A continuation that
    /// starts at E13 inside TMDB's season 1 is still season 1; the UI uses
    /// this flag to pick a different official textless poster for the second
    /// cour instead of repeating the first cour's image.
    public static func seasonStartEpisode(for mapping: MappedArtwork?) -> Int? {
        guard let mapping, mapping.mediaType == "tv",
              let text = mapping.episodeMapping else { return nil }
        return mappedSeasonInfo(in: text).minEpisode
    }

    public static func resolve(
        mapping: MappedArtwork?,
        candidates: DetailHeroCandidates,
        bangumiPortrait: DetailHeroImage?,
        variant: Int = 0
    ) -> DetailHeroArtwork {
        let identity = seasonIdentity(for: mapping)
        let portrait = pickPortrait(identity: identity, candidates: candidates, variant: variant)
            ?? bangumiPortrait
        let wide = pickWide(candidates.backdrops, identity: identity, variant: variant)
        return DetailHeroArtwork(portrait: portrait, wide: wide, identity: identity)
    }

    public static func pickPortrait(
        identity: DetailHeroSeasonIdentity,
        candidates: DetailHeroCandidates,
        variant: Int = 0
    ) -> DetailHeroImage? {
        if identity.season != nil,
           let season = bestTextless(candidates.seasonPosters, aspect: 0.5...0.85, minimumWidth: 1_000, variant: variant)
            ?? bestTextless(candidates.seasonPosters, aspect: 0.5...0.85, minimumWidth: 500, variant: variant) {
            return season
        }
        let fallback = candidates.showPosters + candidates.moviePosters
        return bestTextless(fallback, aspect: 0.5...0.85, minimumWidth: 1_000)
            ?? bestTextless(fallback, aspect: 0.5...0.85, minimumWidth: 500)
    }

    /// Pick the season's wide hero from the show-level TMDB backdrop pool.
    ///
    /// TMDB has no season-specific backdrops, so every season of one show
    /// shares the same quality-sorted pool. Normal seasons walk it in order
    /// (S1 → first, S2 → second, …); a split-cour continuation walks from the
    /// far end so it does not repeat the same TMDB season or steal the next
    /// season's front-ordered pick. When the pool has fewer usable images than
    /// the season index, the walk wraps deterministically.
    public static func pickWide(
        _ images: [DetailHeroImage],
        identity: DetailHeroSeasonIdentity = .show,
        variant: Int = 0
    ) -> DetailHeroImage? {
        let sorted = images
            .filter {
                $0.isTextless
                    && (1.6...1.9).contains($0.aspectRatio)
                    && $0.width >= 1_280
            }
            .sorted(by: qualitySort)
        guard !sorted.isEmpty else { return nil }
        guard let season = identity.season, season > 0 else { return sorted[0] }

        let base = (season - 1) % sorted.count
        guard variant > 0 else { return sorted[base] }

        let mirror = sorted.count - 1 - base
        if mirror != base {
            return sorted[mirror]
        }
        // An odd-sized pool can mirror a middle season onto its own slot.
        // Step forward by half the pool (at least one) to keep the second
        // cour visually distinct; eventually this also wraps with the pool.
        let step = max(1, sorted.count / 2)
        return sorted[(base + step) % sorted.count]
    }

    private static func bestTextless(
        _ images: [DetailHeroImage],
        aspect: ClosedRange<Double>,
        minimumWidth: Int,
        variant: Int = 0
    ) -> DetailHeroImage? {
        let sorted = images
            .filter {
                $0.isTextless
                    && aspect.contains($0.aspectRatio)
                    && $0.width >= minimumWidth
            }
            .sorted(by: qualitySort)
        guard !sorted.isEmpty else { return nil }
        guard variant > 0, sorted.count > 1 else { return sorted[0] }
        return sorted[min(variant, sorted.count - 1)]
    }

    private static func qualitySort(_ lhs: DetailHeroImage, _ rhs: DetailHeroImage) -> Bool {
        if lhs.voteCount != rhs.voteCount { return lhs.voteCount > rhs.voteCount }
        if lhs.width != rhs.width { return lhs.width > rhs.width }
        if lhs.voteAverage != rhs.voteAverage { return lhs.voteAverage > rhs.voteAverage }
        return lhs.fullURL.absoluteString < rhs.fullURL.absoluteString
    }

    private static func mappedSeasonInfo(in text: String) -> (seasons: Set<Int>, minEpisode: Int?) {
        guard let regex = try? NSRegularExpression(pattern: #"S(\d+)E(\d+)"#) else {
            return ([], nil)
        }
        let string = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: string.length))
        var seasons = Set<Int>()
        var minEpisode: Int?
        for match in matches {
            guard match.numberOfRanges > 2,
                  let season = Int(string.substring(with: match.range(at: 1))),
                  let episode = Int(string.substring(with: match.range(at: 2))),
                  season > 0 else { continue }
            seasons.insert(season)
            minEpisode = min(minEpisode ?? episode, episode)
        }
        return (seasons, minEpisode)
    }
}
