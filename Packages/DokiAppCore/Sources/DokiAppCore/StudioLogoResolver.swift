import Foundation
import DokiCore

/// Resolves a Bangumi studio/person to a high-resolution transparent logo:
/// 1. Already-harvested TMDB `production_companies` / TV `networks` (zero extra requests).
/// 2. TMDB `/search/company` (direct queries → Bangumi infobox aliases → corporate-suffix-stripped variants).
/// 3. Wikidata `P154` + Wikimedia Commons transparent PNG/rasterized SVG fallback (when TMDB has no `logo_path`).
///
/// Results are cached in UserDefaults for 30 days (confirmed misses for 7 days).
/// Network errors are never cached so an offline launch retries on recovery.
@MainActor
public final class StudioLogoResolver {
    public typealias Search = @Sendable (String) async throws -> [TMDBCompany]
    public typealias HarvestedLookup = @Sendable (Set<String>) async -> TMDBCompany?
    public typealias WikidataFallback = @Sendable ([String]) async -> (url: URL?, sawResponse: Bool)

    private struct Entry: Codable {
        let url: String?
        let updated: Date
    }

    private let defaults: UserDefaults
    private let cacheKey: String
    private let search: Search
    private let harvestedLookup: HarvestedLookup?
    private let wikidataFallback: WikidataFallback?
    private let now: @Sendable () -> Date
    private let hitTTL: TimeInterval = 30 * 86_400
    private let missTTL: TimeInterval = 7 * 86_400
    private var cache: [String: Entry]
    private var inFlight: [String: Task<(URL?, Bool), Never>] = [:]

    public init(
        defaults: UserDefaults,
        cacheKey: String = "doki.studio-logo-cache.v2",
        now: @escaping @Sendable () -> Date = Date.init,
        harvestedLookup: HarvestedLookup? = nil,
        wikidataFallback: WikidataFallback? = nil,
        search: @escaping Search
    ) {
        self.defaults = defaults
        self.cacheKey = cacheKey
        self.now = now
        self.harvestedLookup = harvestedLookup
        self.wikidataFallback = wikidataFallback
        self.search = search
        self.cache = Self.loadCache(defaults: defaults, key: cacheKey)
    }

    /// A stable key for a Bangumi person/studio. Person IDs are stable across
    /// title rows and the studio page; the cached logo is safe under that key.
    public nonisolated static func cacheKey(personID: Int) -> String {
        "person-\(personID)"
    }

    /// Normalized for TMDB/Wikidata company-name matching: width/diacritic
    /// folded, lowercased, punctuation/whitespace removed. CJK is kept.
    public nonisolated static func normalized(_ raw: String) -> String {
        let folded = raw
            .folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        return String(folded.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || ($0.value >= 0x3000 && $0.value <= 0x9FFF)
        }.map(Character.init))
    }

    /// Strips common English/Japanese legal suffixes (`Co., Ltd.`, `Inc.`,
    /// `LLC`, `Publishers`, `株式会社`, `(Japan)`, etc.) that routinely cause
    /// TMDB `/search/company` to miss canonical short names.
    public nonisolated static func stripCorporateSuffix(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "" }
        let patterns = [
            #"\s*[\(（]\s*(?:Japan|日本|株)\s*[\)）]\s*$"#,
            #"^(?:株式会社|有限会社|合同会社)\s*"#,
            #"\s*(?:株式会社|有限会社|合同会社)$"#,
            #"(?:[,\s]+(?:Co\.?\s*,?\s*Ltd\.?|Inc\.?|Incorporated|L\.?L\.?C\.?|Ltd\.?|Limited|Corp\.?|Corporation|K\.?K\.?|Publishers?|Publishing|Group|Holdings?))+\s*$"#
        ]
        var changed = true
        while changed {
            changed = false
            for pattern in patterns {
                if let range = value.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                    let stripped = value.replacingCharacters(in: range, with: "")
                        .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.-")))
                    if !stripped.isEmpty, stripped != value {
                        value = stripped
                        changed = true
                    }
                }
            }
        }
        return value
    }

    public func isCachedMiss(forKey key: String) -> Bool {
        guard let entry = cache[key], entry.url == nil else { return false }
        return now().timeIntervalSince(entry.updated) < missTTL
    }

    public func cachedURL(forKey key: String) -> URL? {
        guard let entry = cache[key],
              now().timeIntervalSince(entry.updated) < (entry.url == nil ? missTTL : hitTTL) else {
            return nil
        }
        return entry.url.flatMap { URL(string: $0) }
    }

    /// Queries are tried in order:
    /// 0. Harvested TMDB `production_companies` / TV `networks` (in-memory).
    /// 1. Direct queries against TMDB `/search/company`.
    /// 2. Bangumi infobox aliases (`additionalQueries`) when Round 1 missed.
    /// 3. Corporate-suffix-stripped variants against TMDB `/search/company`.
    /// 4. Wikidata `P154` + Wikimedia Commons transparent PNG fallback.
    public func resolve(
        key: String,
        queries: [String],
        additionalQueries: (@Sendable () async -> [String])? = nil
    ) async -> URL? {
        if let cached = cachedURL(forKey: key) { return cached }
        if let entry = cache[key], now().timeIntervalSince(entry.updated) < missTTL {
            return nil
        }
        if let active = inFlight[key] { return await active.value.0 }

        let normalizedQueries = Set(queries.map(Self.normalized).filter { !$0.isEmpty })
        guard !normalizedQueries.isEmpty else { return nil }

        let task = Task<(URL?, Bool), Never> { [search, harvestedLookup, wikidataFallback] in
            var sawResponse = false
            var triedQueries = Set<String>()
            var allQueries = queries
            var matchSet = normalizedQueries

            if let harvestedLookup,
               let company = await harvestedLookup(matchSet),
               let url = company.logoURL(width: 780) {
                return (url, true)
            }

            func attempt(_ list: [String], matching currentMatchSet: Set<String>) async -> URL? {
                for query in list {
                    guard !Task.isCancelled else { return nil }
                    let lowered = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard !lowered.isEmpty, triedQueries.insert(lowered).inserted else { continue }
                    do {
                        let results = try await search(query)
                        sawResponse = true
                        if let company = Self.pick(results, matching: currentMatchSet),
                           let url = company.logoURL(width: 780) {
                            return url
                        }
                    } catch is CancellationError {
                        return nil
                    } catch {
                        continue
                    }
                }
                return nil
            }

            // Round 1: Direct queries.
            if let url = await attempt(queries, matching: matchSet) { return (url, true) }

            // Round 2: Bangumi infobox latin aliases (only when TMDB answered).
            if let additionalQueries, sawResponse {
                let extra = await additionalQueries()
                let fresh = extra.filter { !queries.contains($0) }
                if !fresh.isEmpty {
                    allQueries.append(contentsOf: fresh)
                    matchSet.formUnion(fresh.map(Self.normalized).filter { !$0.isEmpty })
                    if let harvestedLookup,
                       let company = await harvestedLookup(matchSet),
                       let url = company.logoURL(width: 780) {
                        return (url, true)
                    }
                    if let url = await attempt(fresh, matching: matchSet) { return (url, true) }
                }
            }

            // Round 3: Strip corporate legal suffixes (`Co., Ltd.`, `Inc.`, `LLC`, `株式会社`, etc.)
            // and retry TMDB `/search/company` + harvested lookup.
            if sawResponse {
                var strippedQueries: [String] = []
                for q in allQueries {
                    let stripped = Self.stripCorporateSuffix(q)
                    let lowered = stripped.lowercased()
                    if !stripped.isEmpty, !triedQueries.contains(lowered), !strippedQueries.contains(stripped) {
                        strippedQueries.append(stripped)
                    }
                }
                if !strippedQueries.isEmpty {
                    matchSet.formUnion(strippedQueries.map(Self.normalized).filter { !$0.isEmpty })
                    if let harvestedLookup,
                       let company = await harvestedLookup(matchSet),
                       let url = company.logoURL(width: 780) {
                        return (url, true)
                    }
                    if let url = await attempt(strippedQueries, matching: matchSet) { return (url, true) }
                    allQueries.append(contentsOf: strippedQueries)
                }
            }

            // Round 4: Wikidata P154 + Wikimedia Commons transparent PNG fallback.
            if let wikidataFallback, sawResponse, !Task.isCancelled {
                // Prefer suffix-stripped English/latin names first, then Japanese/CJK names.
                let candidates = allQueries.map(Self.stripCorporateSuffix).filter { !$0.isEmpty } + allQueries
                let latinFirst = candidates.filter { !$0.unicodeScalars.contains(where: { $0.value >= 0x3000 }) }
                let cjkLater = candidates.filter { $0.unicodeScalars.contains(where: { $0.value >= 0x3000 }) }
                let prioritized = latinFirst + cjkLater
                let (wikiURL, wikiAnswered) = await wikidataFallback(prioritized)
                if let wikiURL {
                    return (wikiURL, true)
                }
                if !wikiAnswered {
                    // Preserve TMDB's confirmed miss only if Wikidata also had a clean miss;
                    // if Wikidata errored transiently, don't poison the 7-day miss cache.
                    return (nil, false)
                }
            }

            return (nil, sawResponse)
        }
        inFlight[key] = task
        let (url, sawResponse) = await task.value
        inFlight[key] = nil
        if sawResponse {
            cache[key] = Entry(url: url?.absoluteString, updated: now())
            persist()
        }
        return url
    }

    /// Caches a known logo (for example a static curated URL) so the same
    /// person does not spawn a search.
    public func prime(key: String, url: URL) {
        cache[key] = Entry(url: url.absoluteString, updated: now())
        persist()
    }

    public nonisolated static func pick(_ companies: [TMDBCompany], matching normalizedQueries: Set<String>) -> TMDBCompany? {
        let withLogo = companies.filter { $0.logoURL() != nil }
        // Prefer exact normalized match first.
        if let exact = withLogo.first(where: { normalizedQueries.contains(normalized($0.name)) }) {
            return exact
        }
        // Fallback to containment match, guarding against overly short (< 3 char) false positives.
        return withLogo.first { company in
            let candidate = normalized(company.name)
            return normalizedQueries.contains { query in
                let minLen = min(candidate.count, query.count)
                return minLen >= 3 && (candidate.contains(query) || query.contains(candidate))
            }
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        defaults.set(data, forKey: cacheKey)
    }

    private static func loadCache(defaults: UserDefaults, key: String) -> [String: Entry] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else {
            return [:]
        }
        return decoded
    }
}

public extension AppModel {
    /// Starts one TMDB/Wikidata company search for each studio entry. Curated
    /// studios with a verified static wordmark and fixture launches are skipped.
    func resolveStudioLogos(_ studios: [SubjectStudioEntry]) {
        for entry in studios {
            resolveStudioLogo(
                personID: entry.personID,
                name: entry.displayName,
                english: nil,
                curatedID: entry.curatedStudioID
            )
        }
    }

    /// Resolve one Bangumi person to a TMDB/Wikidata transparent studio logo.
    /// The result lands in `studioLogoOverrides` and publishes to the shelf/studio hero.
    func resolveStudioLogo(personID: Int?, name: String, english: String?, curatedID: String?) {
        guard let personID, personID > 0,
              !usesFixtures,
              CuratedStudioLogo.url(for: curatedID) == nil,
              studioLogoOverrides[personID] == nil,
              !studioLogoRequested.contains(personID),
              let resolver = studioLogoResolver else { return }

        let key = StudioLogoResolver.cacheKey(personID: personID)
        if let cached = resolver.cachedURL(forKey: key) {
            studioLogoOverrides[personID] = cached
            return
        }
        if resolver.isCachedMiss(forKey: key) { return }

        var queries: [String] = []
        func add(_ value: String?) {
            guard let value, !value.isEmpty, !queries.contains(value) else { return }
            queries.append(value)
        }
        add(name)
        add(english)
        if let studio = DiscoveryCuration.studio(personID: personID) {
            add(studio.tmdbQueryName)
        }
        for alias in StudioSearchAliases.queries(for: [name, english].compactMap { $0 }) {
            add(alias)
        }
        guard !queries.isEmpty else { return }

        studioLogoRequested.insert(personID)
        Task { @MainActor in
            let url = await resolver.resolve(key: key, queries: queries) { [weak self] in
                guard let self else { return [] }
                return await self.studioAliasQueries(personID: personID)
            }
            studioLogoRequested.remove(personID)
            if let url {
                studioLogoOverrides[personID] = url
            }
        }
    }

    /// Bangumi's name for a Japanese studio is usually CJK, which TMDB's
    /// company search cannot match. Its infobox still carries 英文名/罗马字/
    /// 昵称 aliases (東宝 → “Toho Co.”, 電通 → “Dentsu”, 小学館集英社プロダクション
    /// → “ShoPro”), so fall back to those before caching a miss.
    @MainActor
    func studioAliasQueries(personID: Int) async -> [String] {
        if let cached = studioAliasCache[personID] { return cached }
        guard !usesFixtures else { return [] }
        do {
            let detail = try await catalogClient.personDetail(personID, character: false)
            // Individuals credited as 出品 keep their Bangumi portrait; only
            // companies/organisations get a TMDB/Wikidata company wordmark.
            // Bangumi occasionally mislabels individual seiyuu records as type 2,
            // so also treat seiyuu-only careers as individuals.
            let career = Set((detail.career ?? []).map { $0.lowercased() })
            let isMisclassifiedSeiyuu = detail.type == 2
                && career.contains("seiyu")
                && !career.contains("producer")
            guard detail.type != 1, !isMisclassifiedSeiyuu else {
                studioAliasCache[personID] = []
                return []
            }
            var aliases = detail.latinCompanyAliases
            let rawNames = [detail.name] + aliases
            for mapped in StudioSearchAliases.queries(for: rawNames) where !aliases.contains(mapped) {
                aliases.append(mapped)
            }
            studioAliasCache[personID] = aliases
            return aliases
        } catch {
            // Network failure: no cache entry, retried on a later launch.
            return []
        }
    }

    /// Synchronous cache read for the first frame, before a resolve task runs.
    func cachedStudioLogoURL(personID: Int) -> URL? {
        studioLogoResolver?.cachedURL(forKey: StudioLogoResolver.cacheKey(personID: personID))
    }
}
