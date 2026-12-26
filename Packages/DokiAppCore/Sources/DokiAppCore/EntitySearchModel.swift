import Foundation
import DokiCore

public extension AppModel {
    static func entitySearchKey(scope: SearchScope, query: String) -> String {
        "\(scope.rawValue)|\(query.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    var displayedEntitySearchResults: [SearchEntityResult] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, searchScope.includesEntities else { return [] }
        if usesFixtures {
            return entitySearchError == nil ? library.searchEntities(trimmed, scope: searchScope) : []
        }
        let expected = Self.entitySearchKey(scope: searchScope, query: trimmed)
        if completedEntitySearchKey == expected {
            return entitySearchResults.map { enrichEntityArtwork($0) }
        }
        // Instant 0ms local curated hits while remote request is in flight.
        return EntitySearchMatcher.localCuratedMatches(for: trimmed, scope: searchScope, limit: 12)
            .map { enrichEntityArtwork($0) }
    }

    var spotlightEntityResults: [SearchEntityResult] {
        guard searchScope == .all else { return displayedEntitySearchResults }
        return Array(displayedEntitySearchResults.prefix(12))
    }

    var shouldPromoteEntitiesAboveSubjects: Bool {
        guard searchScope == .all else { return false }
        return EntitySearchMatcher.shouldPromoteEntities(
            entities: spotlightEntityResults,
            subjects: searchResults,
            query: searchQuery
        )
    }

    var hasMoreEntitySearchResults: Bool {
        guard !usesFixtures else { return false }
        guard searchScope != .all && searchScope != .subjects else { return false }
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard completedEntitySearchKey == Self.entitySearchKey(scope: searchScope, query: trimmed) else {
            return false
        }
        return entitySearchTotal > 0 && entitySearchOffset < entitySearchTotal
    }

    var entitySearchDisplayTotal: Int {
        let displayedCount = displayedEntitySearchResults.count
        if usesFixtures || searchScope == .all {
            return displayedCount
        }
        if searchScope == .studios {
            // Bangumi /v0/search/persons total counts both companies and individuals;
            // report exact filtered studio count so the badge never misleads.
            return displayedCount
        }
        return max(entitySearchTotal, displayedCount)
    }

    var combinedSearchDisplayTotal: Int {
        switch searchScope {
        case .all:
            return searchDisplayTotal + spotlightEntityResults.count
        case .subjects:
            return searchDisplayTotal
        case .studios, .voiceActors, .staff, .characters:
            return entitySearchDisplayTotal
        }
    }

    var isSearchingCurrentScope: Bool {
        switch searchScope {
        case .all:
            return isSearching || isSearchingEntities
        case .subjects:
            return isSearching
        case .studios, .voiceActors, .staff, .characters:
            return isSearchingEntities
        }
    }

    func route(for entity: SearchEntityResult) -> AppRoute {
        if let curatedID = entity.curatedStudioID {
            return .discoveryStudio(curatedID)
        }
        if entity.kind == .studio {
            return .studioPerson(personID: entity.bangumiID, fallbackName: entity.displayName)
        }
        return .credit(entity.bangumiID, entity.kind == .character)
    }

    /// Returns dynamic featured idle entities combining live seasonal/popular/followed
    /// studios & creators with daily strided rotation across the curated pools, plus
    /// optional `rotationSeed` for the user-triggered "换一批" control.
    func featuredIdleSearchEntities(
        studioLimit: Int = 6,
        creatorLimit: Int = 6,
        rotationSeed: Int = 0,
        at date: Date = .now
    ) -> [SearchEntityResult] {
        let activeStudios = dynamicActiveIdleStudios()
        let activeCreators = dynamicActiveIdleCreators()
        return EntitySearchMatcher.featuredIdleEntities(
            studioLimit: studioLimit,
            creatorLimit: creatorLimit,
            at: date,
            rotationSeed: rotationSeed,
            activeStudios: activeStudios,
            activeCreators: activeCreators
        ).map { enrichEntityArtwork($0) }
    }

    /// Returns ordered candidate logo URLs for a studio entity (TMDB resolved override ->
    /// curated transparent wordmark -> Bangumi image) so every studio card across Search
    /// renders crisp logos with automatic fallback.
    func studioLogoCandidateURLs(for entity: SearchEntityResult) -> [URL] {
        guard entity.isStudio else { return entity.imageURL.map { [$0] } ?? [] }
        var urls: [URL] = []
        func append(_ url: URL?) {
            guard let url, !urls.contains(url) else { return }
            urls.append(url)
        }
        if entity.bangumiID > 0 {
            append(studioLogoOverrides[entity.bangumiID] ?? cachedStudioLogoURL(personID: entity.bangumiID))
        }
        append(CuratedStudioLogo.url(for: entity.curatedStudioID))
        if let raw = entity.imageURL {
            append(bangumiRoutePolicy.imageURL(raw.absoluteString) ?? raw)
        }
        return urls
    }

    /// Triggers background TMDB company-logo resolution for any studio entities visible
    /// on the Search screen (both curated and arbitrary Bangumi studios).
    func resolveStudioLogos(for entities: [SearchEntityResult]) {
        guard !usesFixtures else { return }
        for entity in entities where entity.isStudio && entity.bangumiID > 0 {
            resolveStudioLogo(
                personID: entity.bangumiID,
                name: entity.displayName,
                english: entity.originalName,
                curatedID: entity.curatedStudioID
            )
        }
    }

    private func dynamicActiveIdleStudios() -> [SearchEntityResult] {
        var counts: [String: (entity: SearchEntityResult, score: Int)] = [:]
        var seenOrder: [String] = []

        func ingest(subject: Subject, weight: Int, badge: String) {
            // 1. Real Bangumi staff credits already cached for this subject (covers arbitrary studios, not only 20 curated).
            if let staff = staffCredits[subject.id] {
                for credit in staff where credit.id > 0 && credit.type == 2 {
                    let curated = DiscoveryCuration.studio(personID: credit.id)
                        ?? DiscoveryCuration.studio(matchingName: credit.name)
                    let key = "person-\(credit.id)"
                    let displayName = curated?.name ?? credit.name
                    let originalName = curated.flatMap {
                        $0.englishName.caseInsensitiveCompare($0.name) == .orderedSame ? nil : $0.englishName
                    } ?? (credit.name.caseInsensitiveCompare(displayName) == .orderedSame ? nil : credit.name)
                    let creditRawImage = [credit.images?.large, credit.images?.medium, credit.images?.small]
                        .compactMap { raw in
                            bangumiRoutePolicy.imageURL(raw) ?? CatalogCredit.approvedCreditImage(raw)
                        }
                        .first
                    let img = CuratedStudioLogo.url(for: curated?.id)
                        ?? studioLogoOverrides[credit.id]
                        ?? cachedStudioLogoURL(personID: credit.id)
                        ?? creditRawImage
                    guard let img else { continue }
                    let entity = SearchEntityResult(
                        id: key,
                        kind: .studio,
                        bangumiID: credit.id,
                        curatedStudioID: curated?.id,
                        displayName: displayName,
                        originalName: originalName,
                        subtitle: badge,
                        careers: ["producer"],
                        summary: curated?.tagline ?? subject.title,
                        imageURL: img,
                        accentHex: curated?.accentHex ?? SearchEntityResult.Kind.studio.defaultAccentHex,
                        collects: 0,
                        matchStrength: 0,
                        isCurated: curated != nil
                    )
                    if let prev = counts[key] {
                        counts[key] = (prev.entity, prev.score + weight)
                    } else {
                        counts[key] = (entity, weight)
                        seenOrder.append(key)
                    }
                }
            }

            // 2. Subject tags/genres mapped against curated studios (available immediately before detail credits load).
            for rawTag in subject.genres {
                guard let curated = DiscoveryCuration.studio(matchingName: rawTag),
                      curated.bangumiPersonID > 0 else { continue }
                let key = "person-\(curated.bangumiPersonID)"
                let entity = SearchEntityResult(
                    id: key,
                    kind: .studio,
                    bangumiID: curated.bangumiPersonID,
                    curatedStudioID: curated.id,
                    displayName: curated.name,
                    originalName: curated.englishName.caseInsensitiveCompare(curated.name) == .orderedSame ? nil : curated.englishName,
                    subtitle: badge,
                    careers: ["producer"],
                    summary: curated.tagline,
                    imageURL: CuratedStudioLogo.url(for: curated.id),
                    accentHex: curated.accentHex,
                    collects: 0,
                    matchStrength: 0,
                    isCurated: true
                )
                if let prev = counts[key] {
                    counts[key] = (prev.entity, prev.score + weight)
                } else {
                    counts[key] = (entity, weight)
                    seenOrder.append(key)
                }
            }
        }

        for subject in popularSubjects.prefix(12) {
            ingest(subject: subject, weight: 3, badge: "本季热播厂牌")
        }
        for subject in seasonPicks.prefix(12) {
            ingest(subject: subject, weight: 2, badge: "本季新番厂牌")
        }
        for subject in allFollowedSubjects.prefix(12) {
            ingest(subject: subject, weight: 2, badge: "常看厂牌")
        }

        return seenOrder
            .compactMap { counts[$0] }
            .sorted { $0.score > $1.score }
            .map(\.entity)
    }

    private func dynamicActiveIdleCreators() -> [SearchEntityResult] {
        var counts: [Int: (entity: SearchEntityResult, score: Int)] = [:]
        var seenOrder: [Int] = []

        func record(personID: Int, name: String, role: String, kind: SearchEntityResult.Kind, imageURL: URL?, weight: Int) {
            guard personID > 0, !name.isEmpty else { return }
            let curated = DiscoveryCuration.searchSpotlightCreators.first { $0.personID == personID }
            let finalName = curated?.name ?? name
            let finalImage = imageURL
                ?? curatedCreatorAvatars[personID]
                ?? curated?.defaultAvatarURL.flatMap { bangumiRoutePolicy.imageURL($0) ?? CatalogCredit.approvedCreditImage($0) }
            // Idle spotlight cards are visual showcase slots: omit creators without a real avatar.
            guard let finalImage else { return }
            let entity = SearchEntityResult(
                id: "person-\(personID)",
                kind: kind,
                bangumiID: personID,
                curatedStudioID: nil,
                displayName: finalName,
                originalName: nil,
                subtitle: role,
                careers: kind == .voiceActor ? ["seiyu"] : ["director"],
                summary: curated?.signature ?? "",
                imageURL: finalImage,
                accentHex: kind.defaultAccentHex,
                collects: 0,
                matchStrength: 0,
                isCurated: curated != nil
            )
            if let prev = counts[personID] {
                counts[personID] = (prev.entity.imageURL != nil ? prev.entity : entity, prev.score + weight)
            } else {
                counts[personID] = (entity, weight)
                seenOrder.append(personID)
            }
        }

        let pool = Array(popularSubjects.prefix(10)) + Array(allFollowedSubjects.prefix(10))
        var visitedSubjects = Set<String>()
        for subject in pool where visitedSubjects.insert(subject.id).inserted {
            if let characters = characterCredits[subject.id] {
                for char in characters.prefix(4) {
                    guard let actor = char.actors?.first, actor.id > 0 else { continue }
                    let img = curatedCreatorAvatars[actor.id]
                    record(personID: actor.id, name: actor.name, role: "声优 · 热播参演", kind: .voiceActor, imageURL: img, weight: 2)
                }
            }
            if let staff = staffCredits[subject.id] {
                for person in staff where person.id > 0 && person.type != 2 {
                    let relation = person.relation ?? ""
                    guard relation.contains("导演") || relation.contains("监督") || relation.contains("音楽") || relation.contains("音乐") else { continue }
                    let img = [person.images?.large, person.images?.medium, person.images?.small]
                        .compactMap { raw in
                            bangumiRoutePolicy.imageURL(raw) ?? CatalogCredit.approvedCreditImage(raw)
                        }
                        .first
                    let roleLabel = relation.contains("音") ? "音乐 · 热播参演" : "监督 · 热播参演"
                    record(personID: person.id, name: person.name, role: roleLabel, kind: .staff, imageURL: img, weight: 1)
                }
            }
        }

        return seenOrder
            .compactMap { counts[$0] }
            .sorted { $0.score > $1.score }
            .map(\.entity)
    }

    /// Unified search entry point across all 6 scopes (`all`, `subjects`, `studios`,
    /// `voiceActors`, `staff`, `characters`).
    func searchForCurrentScope(
        loadMore: Bool = false,
        revalidate: Bool = false,
        debounce: Bool = true
    ) async {
        let scope = searchScope
        switch scope {
        case .subjects:
            await searchCatalog(loadMore: loadMore, revalidate: revalidate, debounce: debounce)
        case .all:
            if loadMore {
                await searchCatalog(loadMore: true, revalidate: revalidate, debounce: false)
            } else {
                async let subjectsTask: Void = searchCatalog(loadMore: false, revalidate: revalidate, debounce: debounce)
                async let entitiesTask: Void = searchEntities(scope: .all, loadMore: false, revalidate: revalidate, debounce: debounce)
                _ = await (subjectsTask, entitiesTask)
            }
        case .studios, .voiceActors, .staff, .characters:
            await searchEntities(scope: scope, loadMore: loadMore, revalidate: revalidate, debounce: debounce)
        }
    }

    func searchEntities(
        scope: SearchScope,
        loadMore: Bool = false,
        revalidate: Bool = false,
        debounce: Bool = true
    ) async {
        guard !usesFixtures else { return }
        guard scope.includesEntities else { return }
        if loadMore && isSearchingEntities { return }

        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = Self.entitySearchKey(scope: scope, query: query)
        let append = loadMore && completedEntitySearchKey == key
        if append && !revalidate && entitySearchTotal > 0 && entitySearchOffset >= entitySearchTotal {
            return
        }

        entitySearchGeneration += 1
        let generation = entitySearchGeneration
        let address = hubURLString
        let readIdentity = catalogReadIdentity

        guard !query.isEmpty else {
            entitySearchResults = []
            entitySearchError = nil
            isSearchingEntities = false
            entitySearchOffset = 0
            entitySearchTotal = 0
            completedEntitySearchKey = ""
            return
        }

        let remoteQuery = (query.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? query)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        isSearchingEntities = true
        defer {
            if entitySearchGeneration == generation {
                isSearchingEntities = false
            }
        }

        let localMatches = append
            ? []
            : EntitySearchMatcher.localCuratedMatches(for: query, scope: scope, limit: 16)
                .map { enrichEntityArtwork($0) }

        do {
            if !append && debounce && !revalidate {
                try await Task.sleep(for: .milliseconds(350))
            }
            try Task.checkCancellation()

            let offset = append ? entitySearchOffset : 0
            let policy = bangumiRoutePolicy
            let resolveImage: @Sendable (String?) -> URL? = { raw in
                policy.imageURL(raw) ?? CatalogCredit.approvedCreditImage(raw)
            }

            let fetched: (items: [SearchEntityResult], rawCount: Int, total: Int, hadError: Bool)
            switch scope {
            case .all:
                fetched = await fetchAllEntities(
                    query: query,
                    remoteQuery: remoteQuery,
                    force: revalidate,
                    resolveImage: resolveImage
                )
            case .studios:
                fetched = try await fetchStudioEntities(
                    query: query,
                    remoteQuery: remoteQuery,
                    offset: offset,
                    force: revalidate,
                    resolveImage: resolveImage
                )
            case .voiceActors:
                fetched = try await fetchVoiceActorEntities(
                    query: query,
                    remoteQuery: remoteQuery,
                    offset: offset,
                    force: revalidate,
                    resolveImage: resolveImage
                )
            case .staff:
                let page = try await searchPersonsWithKanjiFallback(
                    remoteQuery: remoteQuery,
                    careers: scope.personSearchCareers,
                    limit: 24,
                    offset: offset,
                    force: revalidate
                )
                let items = page.data
                    .map { EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage) }
                    .filter { $0.matches(scope: .staff) }
                fetched = (items, page.data.count, page.total, false)
            case .characters:
                let page = try await searchCharactersWithKanjiFallback(
                    remoteQuery: remoteQuery,
                    limit: 24,
                    offset: offset,
                    force: revalidate
                )
                let items = page.data.map {
                    EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage)
                }
                fetched = (items, page.data.count, page.total, false)
            case .subjects:
                return
            }

            try Task.checkCancellation()
            guard address == hubURLString,
                  readIdentity == catalogReadIdentity,
                  entitySearchGeneration == generation,
                  searchScope == scope,
                  searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else {
                return
            }

            let normalizedRemote = fetched.items.map { enrichEntityArtwork($0) }
            if append {
                var seen = Set(entitySearchResults.map(\.id))
                let additions = normalizedRemote.filter { seen.insert($0.id).inserted }
                entitySearchResults += additions
            } else {
                entitySearchResults = EntitySearchMatcher.merge(
                    local: localMatches,
                    remote: normalizedRemote,
                    scope: scope
                )
            }

            entitySearchOffset = offset + fetched.rawCount
            entitySearchTotal = fetched.rawCount == 0 ? entitySearchOffset : fetched.total
            completedEntitySearchKey = key

            if fetched.hadError && entitySearchResults.isEmpty {
                entitySearchError = "相关资料暂时不可用，请稍后重试。"
            } else {
                entitySearchError = nil
            }
            if !append && !entitySearchResults.isEmpty {
                recordLiveSearchQuery(query)
            }
            resolveStudioLogos(for: entitySearchResults)
            noteBangumiRoute()
        } catch is CancellationError {
        } catch {
            syncBangumiCircuitState()
            guard address == hubURLString,
                  readIdentity == catalogReadIdentity,
                  entitySearchGeneration == generation,
                  searchScope == scope,
                  searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else {
                return
            }
            if !append && !localMatches.isEmpty {
                entitySearchResults = localMatches
                entitySearchOffset = localMatches.count
                entitySearchTotal = localMatches.count
                completedEntitySearchKey = key
                entitySearchError = "Bangumi 检索暂不可用，已展示本地收录结果。"
                resolveStudioLogos(for: localMatches)
            } else {
                entitySearchError = "搜索暂时不可用，请检查网络后重试。"
            }
        }
    }

    private func searchPersonsWithKanjiFallback(
        remoteQuery: String,
        careers: [String]?,
        limit: Int,
        offset: Int,
        force: Bool
    ) async throws -> CatalogPersonSearchPage {
        let primary = try await catalogClient.searchPersons(
            remoteQuery,
            careers: careers,
            limit: limit,
            offset: offset,
            force: force
        )
        if !primary.data.isEmpty || offset > 0 {
            return primary
        }
        if let kanjiVariant = SubjectSearch.japaneseKanjiQueryVariant(for: remoteQuery),
           kanjiVariant != remoteQuery,
           let fallback = try? await catalogClient.searchPersons(
               kanjiVariant,
               careers: careers,
               limit: limit,
               offset: 0,
               force: force
           ),
           !fallback.data.isEmpty {
            return fallback
        }
        return primary
    }

    private func searchCharactersWithKanjiFallback(
        remoteQuery: String,
        limit: Int,
        offset: Int,
        force: Bool
    ) async throws -> CatalogCharacterSearchPage {
        let primary = try await catalogClient.searchCharacters(
            remoteQuery,
            limit: limit,
            offset: offset,
            force: force
        )
        if !primary.data.isEmpty || offset > 0 {
            return primary
        }
        if let kanjiVariant = SubjectSearch.japaneseKanjiQueryVariant(for: remoteQuery),
           kanjiVariant != remoteQuery,
           let fallback = try? await catalogClient.searchCharacters(
               kanjiVariant,
               limit: limit,
               offset: 0,
               force: force
           ),
           !fallback.data.isEmpty {
            return fallback
        }
        return primary
    }

    private func fetchVoiceActorEntities(
        query: String,
        remoteQuery: String,
        offset: Int,
        force: Bool,
        resolveImage: @escaping @Sendable (String?) -> URL?
    ) async throws -> (items: [SearchEntityResult], rawCount: Int, total: Int, hadError: Bool) {
        let page = try await searchPersonsWithKanjiFallback(
            remoteQuery: remoteQuery,
            careers: SearchScope.voiceActors.personSearchCareers,
            limit: 24,
            offset: offset,
            force: force
        )
        var items = page.data
            .map { EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage) }
            .filter { $0.matches(scope: .voiceActors) }
        if !items.isEmpty || offset > 0 {
            return (items, page.data.count, page.total, false)
        }

        // Some Bangumi seiyuu records omit the "seiyu" career tag (labelled only as
        // actor/artist). Fall back once to an unfiltered person search and keep
        // individual people matching the query so genuine voice actors are never lost.
        if let unfiltered = try? await searchPersonsWithKanjiFallback(
            remoteQuery: remoteQuery,
            careers: nil,
            limit: 24,
            offset: 0,
            force: force
        ), !unfiltered.data.isEmpty {
            items = unfiltered.data
                .map { EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage) }
                .filter { $0.kind == .voiceActor || ($0.kind == .staff && $0.matchStrength >= 2) }
            if !items.isEmpty {
                return (items, unfiltered.data.count, unfiltered.total, false)
            }
        }
        return (items, page.data.count, page.total, false)
    }

    private func fetchAllEntities(
        query: String,
        remoteQuery: String,
        force: Bool,
        resolveImage: @escaping @Sendable (String?) -> URL?
    ) async -> (items: [SearchEntityResult], rawCount: Int, total: Int, hadError: Bool) {
        async let personsResult: Result<CatalogPersonSearchPage, any Error> = {
            do {
                return .success(try await self.searchPersonsWithKanjiFallback(
                    remoteQuery: remoteQuery,
                    careers: nil,
                    limit: 16,
                    offset: 0,
                    force: force
                ))
            } catch {
                return .failure(error)
            }
        }()
        async let charactersResult: Result<CatalogCharacterSearchPage, any Error> = {
            do {
                return .success(try await self.searchCharactersWithKanjiFallback(
                    remoteQuery: remoteQuery,
                    limit: 8,
                    offset: 0,
                    force: force
                ))
            } catch {
                return .failure(error)
            }
        }()

        let (pRes, cRes) = await (personsResult, charactersResult)
        var combined: [SearchEntityResult] = []
        var rawCount = 0
        var total = 0
        var personFailed = false
        var characterFailed = false

        switch pRes {
        case .success(let page):
            rawCount += page.data.count
            total += page.total
            combined += page.data.map {
                EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage)
            }
        case .failure:
            personFailed = true
        }

        switch cRes {
        case .success(let page):
            rawCount += page.data.count
            total += page.total
            combined += page.data.map {
                EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage)
            }
        case .failure:
            characterFailed = true
        }

        // Never masquerade a failed persons request as "voice actor not found":
        // if either channel errored and nothing matched, surface a retryable error.
        let hadError = (personFailed && characterFailed) || (combined.isEmpty && (personFailed || characterFailed))
        return (combined, rawCount, total, hadError)
    }

    private func fetchStudioEntities(
        query: String,
        remoteQuery: String,
        offset: Int,
        force: Bool,
        resolveImage: @escaping @Sendable (String?) -> URL?
    ) async throws -> (items: [SearchEntityResult], rawCount: Int, total: Int, hadError: Bool) {
        let pageSize = 30
        let firstPage = try await searchPersonsWithKanjiFallback(
            remoteQuery: remoteQuery,
            careers: nil,
            limit: pageSize,
            offset: offset,
            force: force
        )
        var filtered = firstPage.data
            .map { EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage) }
            .filter { $0.matches(scope: .studios) }
        var consumed = firstPage.data.count
        let total = firstPage.total

        // Bangumi /v0/search/persons mixes individuals and companies. When the
        // first page yields few companies and more upstream rows exist, scan one
        // extra page so genuine studios are not crowded out.
        if offset == 0 && filtered.count < 3 && consumed > 0 && consumed < total {
            if let secondPage = try? await catalogClient.searchPersons(
                remoteQuery,
                careers: nil,
                limit: pageSize,
                offset: consumed,
                force: force
            ) {
                consumed += secondPage.data.count
                filtered += secondPage.data
                    .map { EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage) }
                    .filter { $0.matches(scope: .studios) }
            }
        }
        return (filtered, consumed, total, false)
    }

    private func enrichEntityArtwork(_ entity: SearchEntityResult) -> SearchEntityResult {
        var resolvedURL = entity.imageURL
        if entity.isStudio {
            let tmdbOverride = entity.bangumiID > 0
                ? (studioLogoOverrides[entity.bangumiID] ?? cachedStudioLogoURL(personID: entity.bangumiID))
                : nil
            let curatedLogo = CuratedStudioLogo.url(for: entity.curatedStudioID)
            let bangumiRewritten = entity.imageURL.map { bangumiRoutePolicy.imageURL($0.absoluteString) ?? $0 }
            resolvedURL = tmdbOverride ?? curatedLogo ?? bangumiRewritten
        } else if let url = entity.imageURL,
                  let rewritten = bangumiRoutePolicy.imageURL(url.absoluteString) {
            resolvedURL = rewritten
        }
        guard resolvedURL != entity.imageURL else { return entity }
        return SearchEntityResult(
            id: entity.id,
            kind: entity.kind,
            bangumiID: entity.bangumiID,
            curatedStudioID: entity.curatedStudioID,
            displayName: entity.displayName,
            originalName: entity.originalName,
            subtitle: entity.subtitle,
            careers: entity.careers,
            summary: entity.summary,
            imageURL: resolvedURL,
            accentHex: entity.accentHex,
            collects: entity.collects,
            matchStrength: entity.matchStrength,
            isCurated: entity.isCurated
        )
    }
}
