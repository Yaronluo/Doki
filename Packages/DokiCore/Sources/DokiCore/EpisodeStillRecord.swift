import Foundation

/// Persistent episode-still metadata (rebuildable). Playback state never enters.
/// Schema is independent from the legacy bare `[bgmEpisodeId: url]` blob.
public struct EpisodeStillRecord: Codable, Sendable, Hashable {
    /// Bump when stored still selection changes: version 4 adds anime movie
    /// still resolution so previously cached empty movie records refresh.
    public static let schemaVersion = 4
    /// Bump when title / overview / airing assembly rules change (izuko `TEXT_VERSION`).
    /// Version 2 persists per-episode TMDB overviews and localized titles alongside stills.
    /// Version 3 persists localized TMDB promotional taglines (`tagline`).
    /// Version 4 adds TMDB `overview` Traditional→Simplified Chinese fallback via `translations`.
    public static let textVersion = 4

    public var version: Int
    /// TMDB language used when this record was built.
    public var language: String
    /// Public-map stills build key; mismatch means the map changed.
    public var mapRef: String?
    public var fetchedAt: Date
    /// Bangumi episode id → absolute HTTPS TMDB still URL (card size).
    public var images: [Int: String]
    /// Bangumi episode id → localized TMDB episode overview (`language`).
    public var episodeOverviews: [Int: String]
    /// Bangumi episode id → localized TMDB episode title (`language`).
    public var episodeTitles: [Int: String]
    /// Newest Bangumi air date covered when built (`YYYY-MM-DD`), if any.
    public var newestAirDate: String?
    /// Localized show overview (`language`); Bangumi synopsis remains primary.
    public var showOverview: String?
    /// Overview for this Bangumi subject’s own season (izuko `subjectOverview`).
    public var subjectOverview: String?
    /// Localized title for non-Chinese UIs only (izuko `subjectTitle`).
    public var subjectTitle: String?
    /// Localized TMDB promotional tagline (`tagline`), if present.
    public var tagline: String?
    public var textVersion: Int
    /// Airing snapshot taken with the season fetch.
    public var airing: TMDBAiring?

    public init(
        version: Int = schemaVersion,
        language: String,
        mapRef: String? = nil,
        fetchedAt: Date = .now,
        images: [Int: String],
        episodeOverviews: [Int: String] = [:],
        episodeTitles: [Int: String] = [:],
        newestAirDate: String? = nil,
        showOverview: String? = nil,
        subjectOverview: String? = nil,
        subjectTitle: String? = nil,
        tagline: String? = nil,
        textVersion: Int = textVersion,
        airing: TMDBAiring? = nil
    ) {
        self.version = version
        self.language = TMDBLanguage.normalized(language)
        self.mapRef = mapRef
        self.fetchedAt = fetchedAt
        self.images = images
        self.episodeOverviews = Self.trimmedMap(episodeOverviews)
        self.episodeTitles = Self.trimmedMap(episodeTitles)
        self.newestAirDate = newestAirDate
        self.showOverview = Self.trimmed(showOverview)
        self.subjectOverview = Self.trimmed(subjectOverview)
        self.subjectTitle = Self.trimmed(subjectTitle)
        self.tagline = Self.trimmed(tagline)
        self.textVersion = textVersion
        self.airing = airing
    }

    private enum CodingKeys: String, CodingKey {
        case version, language, mapRef, fetchedAt, images, episodeOverviews, episodeTitles
        case newestAirDate, showOverview, subjectOverview, subjectTitle, tagline, textVersion, airing
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        language = TMDBLanguage.normalized(try c.decode(String.self, forKey: .language))
        mapRef = try c.decodeIfPresent(String.self, forKey: .mapRef)
        fetchedAt = try c.decode(Date.self, forKey: .fetchedAt)
        images = try c.decode([Int: String].self, forKey: .images)
        episodeOverviews = Self.trimmedMap(try c.decodeIfPresent([Int: String].self, forKey: .episodeOverviews) ?? [:])
        episodeTitles = Self.trimmedMap(try c.decodeIfPresent([Int: String].self, forKey: .episodeTitles) ?? [:])
        newestAirDate = try c.decodeIfPresent(String.self, forKey: .newestAirDate)
        showOverview = Self.trimmed(try c.decodeIfPresent(String.self, forKey: .showOverview))
        subjectOverview = Self.trimmed(try c.decodeIfPresent(String.self, forKey: .subjectOverview))
        subjectTitle = Self.trimmed(try c.decodeIfPresent(String.self, forKey: .subjectTitle))
        tagline = Self.trimmed(try c.decodeIfPresent(String.self, forKey: .tagline))
        textVersion = try c.decodeIfPresent(Int.self, forKey: .textVersion) ?? 1
        airing = try c.decodeIfPresent(TMDBAiring.self, forKey: .airing)
    }

    public var urlMap: [Int: URL] {
        var result: [Int: URL] = [:]
        for (id, raw) in images {
            guard let url = URL(string: raw),
                  let normalized = DirectTMDBClient.normalizedEpisodeStillURL(url) else { continue }
            result[id] = normalized
        }
        return result
    }

    public func matches(language: String, mapRef: String?) -> Bool {
        version == Self.schemaVersion
            && self.language == TMDBLanguage.normalized(language)
            && self.mapRef == mapRef
            && textVersion >= Self.textVersion
    }

    /// True when a newer Bangumi air date is wanted than this record covers.
    public func needsRefresh(wantedNewestAirDate: String?) -> Bool {
        guard let wanted = wantedNewestAirDate?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              wanted.count == 10 else { return false }
        guard let covered = newestAirDate, covered.count == 10 else { return true }
        return wanted > covered
    }

    public func airingNeedsRefresh(today: String = TMDBAiring.todayString()) -> Bool {
        guard !images.isEmpty || !episodeOverviews.isEmpty || !episodeTitles.isEmpty
            || subjectOverview != nil || showOverview != nil else { return false }
        guard let airing else { return true }
        return airing.needsRefresh(today: today)
    }

    private static func trimmed(_ value: String?) -> String? {
        value?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    private static func trimmedMap(_ raw: [Int: String]) -> [Int: String] {
        var result: [Int: String] = [:]
        result.reserveCapacity(raw.count)
        for (id, value) in raw {
            if let cleaned = trimmed(value) {
                result[id] = cleaned
            }
        }
        return result
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

public extension MappedArtwork {
    /// Cache key for still metadata: still refs + episode mapping column.
    var stillsBuildKey: String? {
        if !stillReferences.isEmpty {
            return stillReferences.joined(separator: " ") + "\t" + (episodeMapping ?? "")
        }
        if mediaType == "movie", mediaID > 0 {
            return "movie/\(mediaID)\t"
        }
        return nil
    }
}

/// Result of one TMDB still resolution pass.
public struct EpisodeStillResolution: Sendable, Hashable {
    public var images: [Int: URL]
    public var episodeOverviews: [Int: String]
    public var episodeTitles: [Int: String]
    public var mapRef: String?
    public var language: String
    public var newestCoveredAirDate: String?
    public var showOverview: String?
    public var subjectOverview: String?
    public var subjectTitle: String?
    public var tagline: String?
    public var airing: TMDBAiring?

    public init(
        images: [Int: URL],
        episodeOverviews: [Int: String] = [:],
        episodeTitles: [Int: String] = [:],
        mapRef: String? = nil,
        language: String,
        newestCoveredAirDate: String? = nil,
        showOverview: String? = nil,
        subjectOverview: String? = nil,
        subjectTitle: String? = nil,
        tagline: String? = nil,
        airing: TMDBAiring? = nil
    ) {
        self.images = images
        self.episodeOverviews = episodeOverviews
        self.episodeTitles = episodeTitles
        self.mapRef = mapRef
        self.language = TMDBLanguage.normalized(language)
        self.newestCoveredAirDate = newestCoveredAirDate
        self.showOverview = showOverview
        self.subjectOverview = subjectOverview
        self.subjectTitle = subjectTitle
        self.tagline = tagline
        self.airing = airing
    }

    public var record: EpisodeStillRecord {
        EpisodeStillRecord(
            language: language,
            mapRef: mapRef,
            images: Dictionary(uniqueKeysWithValues: images.map { ($0.key, $0.value.absoluteString) }),
            episodeOverviews: episodeOverviews,
            episodeTitles: episodeTitles,
            newestAirDate: newestCoveredAirDate,
            showOverview: showOverview,
            subjectOverview: subjectOverview,
            subjectTitle: subjectTitle,
            tagline: tagline,
            airing: airing
        )
    }
}
