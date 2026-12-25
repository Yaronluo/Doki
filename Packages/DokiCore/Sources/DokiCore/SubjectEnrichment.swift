import Foundation

/// Independent persistent TMDB metadata for one Bangumi subject (overview / show
/// overview / tagline). Kept separate from `EpisodeStillRecord` so viewport cards
/// can hydrate Chinese synopses on frame 0 without loading episodes or stills.
public struct SubjectTMDBEnrichment: Codable, Sendable, Equatable {
    public static let currentVersion = 1

    public var version: Int
    public var language: String
    public var mapRef: String?
    public var tmdbMediaType: String?
    public var tmdbID: Int?
    public var tmdbSeason: Int?
    public var subjectOverview: String?
    public var showOverview: String?
    public var tagline: String?
    public var updatedAt: Date

    public init(
        version: Int = SubjectTMDBEnrichment.currentVersion,
        language: String,
        mapRef: String? = nil,
        tmdbMediaType: String? = nil,
        tmdbID: Int? = nil,
        tmdbSeason: Int? = nil,
        subjectOverview: String? = nil,
        showOverview: String? = nil,
        tagline: String? = nil,
        updatedAt: Date = .now
    ) {
        self.version = version
        self.language = TMDBLanguage.normalized(language)
        self.mapRef = mapRef
        self.tmdbMediaType = tmdbMediaType
        self.tmdbID = tmdbID
        self.tmdbSeason = tmdbSeason
        self.subjectOverview = Self.trimmed(subjectOverview)
        self.showOverview = Self.trimmed(showOverview)
        self.tagline = Self.trimmed(tagline)
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case version, language, mapRef, tmdbMediaType, tmdbID, tmdbSeason
        case subjectOverview, showOverview, tagline, updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        language = TMDBLanguage.normalized(
            try container.decodeIfPresent(String.self, forKey: .language) ?? TMDBLanguage.default
        )
        mapRef = try container.decodeIfPresent(String.self, forKey: .mapRef)
        tmdbMediaType = try container.decodeIfPresent(String.self, forKey: .tmdbMediaType)
        tmdbID = try container.decodeIfPresent(Int.self, forKey: .tmdbID)
        tmdbSeason = try container.decodeIfPresent(Int.self, forKey: .tmdbSeason)
        subjectOverview = Self.trimmed(try container.decodeIfPresent(String.self, forKey: .subjectOverview))
        showOverview = Self.trimmed(try container.decodeIfPresent(String.self, forKey: .showOverview))
        tagline = Self.trimmed(try container.decodeIfPresent(String.self, forKey: .tagline))
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
    }

    public func matches(language: String, mapRef: String? = nil) -> Bool {
        guard version == Self.currentVersion,
              self.language == TMDBLanguage.normalized(language) else { return false }
        if let mapRef, self.mapRef != mapRef { return false }
        return true
    }

    public var preferredOverview: String? {
        Self.trimmed(subjectOverview) ?? Self.trimmed(showOverview)
    }

    private static func trimmed(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
