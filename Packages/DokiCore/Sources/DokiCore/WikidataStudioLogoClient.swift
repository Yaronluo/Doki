import Foundation

/// Low-frequency fallback logo resolver powered by Wikidata (`P154` logo image)
/// and Wikimedia Commons (`imageinfo` with `iiurlwidth=800`).
///
/// Only invoked after TMDB `/search/company` and harvested TV `networks` /
/// `production_companies` produce no logo (for example anime production
/// committee / merchandising / publishing companies such as Movic or Houbunsha
/// whose TMDB entries lack `logo_path`).
///
/// Quality guardrails:
/// - Rejects human entities (`P31` containing `Q5`).
/// - Requires a normalized label/alias match against the caller's query set.
/// - Accepts ONLY `image/svg+xml` (server-rasterized to crisp 800px PNG by
///   Wikimedia Commons `thumburl`) or `image/png` with `>= 240×40px`.
/// - Strictly rejects `image/jpeg` photos/scans.
public struct WikidataStudioLogoClient: Sendable {
    public static let shared = WikidataStudioLogoClient()
    public static let userAgent = "Doki/1.0 (https://github.com/doki-anime; studio-logo-lookup)"

    private let http: DirectHTTP
    private let thumbWidth: Int

    public init(http: DirectHTTP = DirectHTTP(), thumbWidth: Int = 800) {
        self.http = http
        self.thumbWidth = max(320, thumbWidth)
    }

    /// Resolves the first matching high-resolution transparent logo URL for
    /// `queries` (tried in order, capped to the first 3 distinct variants).
    /// Returns `(url, sawResponse)` so callers only cache confirmed misses when
    /// Wikidata actually answered.
    public func resolveLogo(queries: [String]) async -> (url: URL?, sawResponse: Bool) {
        var uniqueQueries: [String] = []
        var seenQuery = Set<String>()
        for raw in queries {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 64 else { continue }
            if seenQuery.insert(trimmed.lowercased()).inserted {
                uniqueQueries.append(trimmed)
            }
            if uniqueQueries.count >= 3 { break }
        }
        guard !uniqueQueries.isEmpty else { return (nil, false) }

        let matchSet = Set(uniqueQueries.map(Self.normalized).filter { !$0.isEmpty })
        guard !matchSet.isEmpty else { return (nil, false) }

        var sawResponse = false
        for query in uniqueQueries {
            guard !Task.isCancelled else { return (nil, false) }
            let lang = query.unicodeScalars.contains(where: { $0.value >= 0x3000 }) ? "ja" : "en"
            do {
                let candidateIDs = try await searchEntityIDs(query: query, language: lang)
                sawResponse = true
                guard !candidateIDs.isEmpty else { continue }
                let entities = try await fetchEntities(ids: candidateIDs)
                let exactIDs = candidateIDs.filter { entities[$0]?.matchesExactly(normalizedQueries: matchSet) == true }
                let partialIDs = candidateIDs.filter { entities[$0]?.matchesExactly(normalizedQueries: matchSet) != true }
                for entityID in exactIDs + partialIDs {
                    guard let entity = entities[entityID],
                          !entity.isHuman,
                          entity.matches(normalizedQueries: matchSet),
                          let filename = entity.logoFilename else { continue }
                    if let logoURL = try await fetchCommonsPNGURL(filename: filename) {
                        return (logoURL, true)
                    }
                }
            } catch is CancellationError {
                return (nil, false)
            } catch {
                continue
            }
        }
        return (nil, sawResponse)
    }

    private func searchEntityIDs(query: String, language: String) async throws -> [String] {
        var parts = URLComponents(string: "https://www.wikidata.org/w/api.php")!
        parts.queryItems = [
            URLQueryItem(name: "action", value: "wbsearchentities"),
            URLQueryItem(name: "search", value: query),
            URLQueryItem(name: "language", value: language),
            URLQueryItem(name: "limit", value: "4"),
            URLQueryItem(name: "format", value: "json")
        ]
        var req = URLRequest(url: parts.url!)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let data = try await http.send(req, timeout: 6).checked()
        let decoded = try JSONDecoder().decode(SearchResponse.self, from: data)
        return decoded.search.map(\.id)
    }

    private func fetchEntities(ids: [String]) async throws -> [String: Entity] {
        var parts = URLComponents(string: "https://www.wikidata.org/w/api.php")!
        parts.queryItems = [
            URLQueryItem(name: "action", value: "wbgetentities"),
            URLQueryItem(name: "ids", value: ids.joined(separator: "|")),
            URLQueryItem(name: "props", value: "claims|labels|aliases"),
            URLQueryItem(name: "format", value: "json")
        ]
        var req = URLRequest(url: parts.url!)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let data = try await http.send(req, timeout: 6).checked()
        let decoded = try JSONDecoder().decode(EntitiesResponse.self, from: data)
        return decoded.entities ?? [:]
    }

    private func fetchCommonsPNGURL(filename: String) async throws -> URL? {
        let normalizedTitle = filename.hasPrefix("File:") ? filename : "File:\(filename)"
        var parts = URLComponents(string: "https://commons.wikimedia.org/w/api.php")!
        parts.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "titles", value: normalizedTitle),
            URLQueryItem(name: "prop", value: "imageinfo"),
            URLQueryItem(name: "iiprop", value: "url|mime|size"),
            URLQueryItem(name: "iiurlwidth", value: String(thumbWidth)),
            URLQueryItem(name: "format", value: "json")
        ]
        var req = URLRequest(url: parts.url!)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let data = try await http.send(req, timeout: 6).checked()
        let decoded = try JSONDecoder().decode(CommonsQueryResponse.self, from: data)
        guard let info = decoded.query?.pages?.values.first?.imageinfo?.first else { return nil }
        return Self.selectAcceptableCommonsURL(from: info)
    }

    internal static func selectAcceptableCommonsURL(from info: CommonsImageInfo) -> URL? {
        let mime = (info.mime ?? "").lowercased()
        let isSVG = mime == "image/svg+xml"
        let isPNG = mime == "image/png"
        guard isSVG || isPNG else { return nil }

        if isPNG {
            let w = info.width ?? 0
            let h = info.height ?? 0
            guard max(w, h) >= 240, min(w, h) >= 40 else { return nil }
        }

        // For SVGs we MUST take `thumburl` (which Wikimedia Commons server-side
        // rasterizes to a crisp transparent PNG). For PNGs prefer `thumburl`
        // when downscaling huge files, falling back to `url`.
        let rawURLString: String? = isSVG ? info.thumburl : (info.thumburl ?? info.url)
        guard let rawURLString, let url = Self.sanitizedWikimediaURL(rawURLString) else { return nil }
        if isSVG && !url.path.lowercased().hasSuffix(".png") {
            return nil
        }
        return url
    }

    internal static func sanitizedWikimediaURL(_ raw: String) -> URL? {
        guard var components = URLComponents(string: raw),
              components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(),
              host == "upload.wikimedia.org" else {
            return nil
        }
        if let items = components.queryItems {
            let kept = items.filter { !$0.name.lowercased().hasPrefix("utm_") }
            components.queryItems = kept.isEmpty ? nil : kept
        }
        return components.url
    }

    internal static func normalized(_ raw: String) -> String {
        let folded = raw
            .folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        return String(folded.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || ($0.value >= 0x3000 && $0.value <= 0x9FFF)
        }.map(Character.init))
    }

    // MARK: - Decodable Models

    private struct SearchResponse: Decodable {
        struct Item: Decodable { let id: String }
        let search: [Item]
    }

    private struct EntitiesResponse: Decodable {
        let entities: [String: Entity]?
    }

    private struct Entity: Decodable {
        struct TextValue: Decodable { let value: String }
        struct Statement: Decodable {
            struct Mainsnak: Decodable {
                struct DataValue: Decodable {
                    enum Value: Decodable {
                        case string(String)
                        case entityID(String)
                        case other

                        private struct EntityRef: Decodable { let id: String }

                        init(from decoder: any Decoder) throws {
                            let container = try decoder.singleValueContainer()
                            if let s = try? container.decode(String.self) {
                                self = .string(s)
                            } else if let ref = try? container.decode(EntityRef.self) {
                                self = .entityID(ref.id)
                            } else {
                                self = .other
                            }
                        }
                    }
                    let value: Value?
                }
                let datavalue: DataValue?
            }
            let mainsnak: Mainsnak?
        }

        let labels: [String: TextValue]?
        let aliases: [String: [TextValue]]?
        let claims: [String: [Statement]]?

        var isHuman: Bool {
            guard let p31 = claims?["P31"] else { return false }
            return p31.contains { stmt in
                if case .entityID("Q5") = stmt.mainsnak?.datavalue?.value { return true }
                return false
            }
        }

        var logoFilename: String? {
            guard let p154 = claims?["P154"] else { return nil }
            for stmt in p154 {
                if case .string(let name) = stmt.mainsnak?.datavalue?.value, !name.isEmpty {
                    return name
                }
            }
            return nil
        }

        private func normalizedNames() -> [String] {
            var candidates: [String] = []
            if let labels {
                for key in ["en", "ja", "zh", "zh-hans", "zh-cn"] {
                    if let val = labels[key]?.value { candidates.append(val) }
                }
            }
            if let aliases {
                for key in ["en", "ja", "zh"] {
                    if let list = aliases[key] {
                        candidates.append(contentsOf: list.map(\.value))
                    }
                }
            }
            return candidates
                .map(WikidataStudioLogoClient.normalized)
                .filter { !$0.isEmpty }
        }

        func matchesExactly(normalizedQueries: Set<String>) -> Bool {
            normalizedNames().contains(where: { normalizedQueries.contains($0) })
        }

        func matches(normalizedQueries: Set<String>) -> Bool {
            for candidate in normalizedNames() {
                for query in normalizedQueries {
                    if candidate == query { return true }
                    let minLen = min(candidate.count, query.count)
                    if minLen >= 3 && (candidate.contains(query) || query.contains(candidate)) {
                        return true
                    }
                }
            }
            return false
        }
    }

    private struct CommonsQueryResponse: Decodable {
        struct Query: Decodable {
            struct Page: Decodable {
                let imageinfo: [CommonsImageInfo]?
            }
            let pages: [String: Page]?
        }
        let query: Query?
    }

    internal struct CommonsImageInfo: Decodable {
        let url: String?
        let thumburl: String?
        let mime: String?
        let width: Int?
        let height: Int?
    }
}
