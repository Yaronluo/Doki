import Foundation

/// Optional artwork hints for recent Bangumi chart entries. The live Bangumi chart
/// supplies every subject ID; this data cannot add a title to the carousel.
public struct DiscoveryArtworkSeed: Decodable, Sendable {
    public struct Entry: Decodable, Sendable {
        private let backdrop: String?
        private let logo: String?
        private let portrait: String?
        private let logoAspect: Double?

        public var backdropURL: URL? { Self.image(backdrop, size: "w1280") }
        public var logoURL: URL? { Self.image(logo, size: "w500") }
        public var portraitURL: URL? { Self.image(portrait, size: "w780") }
        public var aspect: Double? { logoAspect.flatMap { (0.2...15).contains($0) ? $0 : nil } }

        private static func image(_ path: String?, size: String) -> URL? {
            path.flatMap(ArtworkMapParser.imagePath).flatMap { URL(string: "https://image.tmdb.org/t/p/\(size)" + $0) }
        }
    }

    private let expiresAt: Date
    private let entries: [String: Entry]

    public static let bundled: DiscoveryArtworkSeed? = {
        guard let url = Bundle.module.url(forResource: "DiscoveryArtworkSeed", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(DiscoveryArtworkSeed.self, from: data)
    }()

    public func artwork(for bangumiID: Int, now: Date = .now) -> Entry? {
        guard now < expiresAt else { return nil }
        return entries[String(bangumiID)]
    }
}
