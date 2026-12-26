import Foundation
import DokiCore

/// Resolves a Bangumi studio/person to a TMDB company logo, then falls back to
/// the existing Bangumi URL. TMDB lookups go through the same `DirectTMDBClient`
/// (personal token or the Doki relay) and are cached in UserDefaults for 30
/// days; a confirmed miss is cached for 7 days. Network errors are not cached so
/// an offline launch can retry after the relay/network recovers.
@MainActor
public final class StudioLogoResolver {
    public typealias Search = @Sendable (String) async throws -> [TMDBCompany]

    private struct Entry: Codable {
        let url: String?
        let updated: Date
    }

    private let defaults: UserDefaults
    private let cacheKey: String
    private let search: Search
    private let now: @Sendable () -> Date
    private let hitTTL: TimeInterval = 30 * 86_400
    private let missTTL: TimeInterval = 7 * 86_400
    private var cache: [String: Entry]
    private var inFlight: [String: Task<(URL?, Bool), Never>] = [:]

    public init(
        defaults: UserDefaults,
        cacheKey: String = "doki.studio-logo-cache.v1",
        now: @escaping @Sendable () -> Date = Date.init,
        search: @escaping Search
    ) {
        self.defaults = defaults
        self.cacheKey = cacheKey
        self.now = now
        self.search = search
        self.cache = Self.loadCache(defaults: defaults, key: cacheKey)
    }

    /// A stable key for a Bangumi person/studio. Person IDs are stable across
    /// title rows and the studio page; the cached logo is safe under that key.
    public nonisolated static func cacheKey(personID: Int) -> String {
        "person-\(personID)"
    }

    /// Normalized for TMDB company-name matching: width/diacritic folded,
    /// lowercased, punctuation/whitespace removed. CJK is kept.
    public nonisolated static func normalized(_ raw: String) -> String {
        let folded = raw
            .folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        return String(folded.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || ($0.value >= 0x3000 && $0.value <= 0x9FFF)
        }.map(Character.init))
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

    /// Queries are tried in order (display name, Bangumi name, curated English
    /// name). A result is accepted only when its normalized name contains, or is
    /// contained by, one of the queries; this avoids using an unrelated company
    /// logo for an ambiguous short name.
    ///
    /// `additionalQueries` runs only when the first round produced a real TMDB
    /// response but no acceptable logo (typically a CJK-only studio name). It
    /// supplies latin aliases parsed from Bangumi's infobox — 東宝 → “Toho Co.”,
    /// 電通 → “Dentsu” — so those studios still resolve instead of being cached
    /// as a miss for a week.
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

        let task = Task<(URL?, Bool), Never> { [search] in
            var sawResponse = false
            func attempt(_ list: [String], matching matchSet: Set<String>) async -> URL? {
                for query in list {
                    guard !Task.isCancelled else { return nil }
                    do {
                        let results = try await search(query)
                        sawResponse = true
                        if let company = Self.pick(results, matching: matchSet),
                           let url = company.logoURL(width: 780) {
                            return url
                        }
                    } catch is CancellationError {
                        return nil
                    } catch {
                        // A relay error is not a confirmed TMDB miss; do not cache
                        // it, so a later launch can retry after deployment/network.
                        continue
                    }
                }
                return nil
            }

            if let url = await attempt(queries, matching: normalizedQueries) { return (url, true) }
            // No alias round when TMDB never answered: fetching Bangumi person
            // detail cannot help an offline relay, and the caller retries later.
            if let additionalQueries, sawResponse {
                let extra = await additionalQueries()
                let fresh = extra.filter { !queries.contains($0) }
                let combined = normalizedQueries.union(fresh.map(Self.normalized).filter { !$0.isEmpty })
                if combined.count > normalizedQueries.count {
                    if let url = await attempt(fresh, matching: combined) { return (url, true) }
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
        companies
            .filter { $0.logoURL() != nil }
            .first { company in
                let candidate = normalized(company.name)
                return normalizedQueries.contains { query in
                    candidate == query || candidate.contains(query) || query.contains(candidate)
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
    /// Starts one TMDB company search for each studio entry. Curated studios
    /// with a verified static wordmark and fixture launches are skipped.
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

    /// Resolve one Bangumi person to a TMDB company logo. The result lands in
    /// `studioLogoOverrides` and publishes to the shelf/studio hero.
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
            // companies/organisations get a TMDB company wordmark. Bangumi
            // occasionally mislabels individual seiyuu records as type 2, so
            // also treat seiyuu-only careers as individuals.
            let career = Set((detail.career ?? []).map { $0.lowercased() })
            let isMisclassifiedSeiyuu = detail.type == 2
                && career.contains("seiyu")
                && !career.contains("producer")
            guard detail.type != 1, !isMisclassifiedSeiyuu else {
                studioAliasCache[personID] = []
                return []
            }
            let aliases = detail.latinCompanyAliases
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
