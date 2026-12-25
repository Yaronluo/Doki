import Foundation

/// An optional image enhancement keyed by stable Bangumi episode identity.
/// No source URLs or TMDB credentials cross this boundary.
public struct CatalogEpisodeArtwork: Decodable, Sendable {
    public struct Entry: Decodable, Sendable {
        public let bgmEpisodeId: Int
        public let stillURL: String
    }
    public let state: String
    public let data: [Entry]
    public init(state: String, data: [Entry]) { self.state = state; self.data = data }

    public func imageURLs(hubURL: URL) -> [Int: URL] {
        guard state == "ready", ["http", "https"].contains(hubURL.scheme), hubURL.host != nil,
              hubURL.user == nil, hubURL.password == nil, hubURL.query == nil, hubURL.fragment == nil else { return [:] }
        var result: [Int: URL] = [:]
        for entry in data.prefix(1000) where entry.bgmEpisodeId > 0 {
            guard entry.stillURL.range(of: #"^/v1/artwork/tmdb-still/[A-Za-z0-9_-]+\.(jpg|png|webp)$"#, options: .regularExpression) != nil,
                  let url = URL(string: entry.stillURL, relativeTo: hubURL)?.absoluteURL else { continue }
            result[entry.bgmEpisodeId] = url
        }
        return result
    }
}
