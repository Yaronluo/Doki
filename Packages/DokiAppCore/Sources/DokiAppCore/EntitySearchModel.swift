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
            return entitySearchResults
        }
        // Instant 0ms local curated hits while remote request is in flight.
        return EntitySearchMatcher.localCuratedMatches(for: trimmed, scope: searchScope, limit: 12)
            .map { rewriteEntityArtwork($0) }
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

    func featuredIdleSearchEntities(studioLimit: Int = 6, creatorLimit: Int = 6) -> [SearchEntityResult] {
        EntitySearchMatcher.featuredIdleEntities(studioLimit: studioLimit, creatorLimit: creatorLimit)
            .map { rewriteEntityArtwork($0) }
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
                .map { rewriteEntityArtwork($0) }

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
                let page = try await catalogClient.searchPersons(
                    remoteQuery,
                    careers: scope.personSearchCareers,
                    limit: 24,
                    offset: offset,
                    force: revalidate
                )
                let items = page.data
                    .map { EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage) }
                    .filter { $0.matches(scope: .voiceActors) }
                fetched = (items, page.data.count, page.total, false)
            case .staff:
                let page = try await catalogClient.searchPersons(
                    remoteQuery,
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
                let page = try await catalogClient.searchCharacters(
                    remoteQuery,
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

            let normalizedRemote = fetched.items.map { rewriteEntityArtwork($0) }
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
            } else {
                entitySearchError = "搜索暂时不可用，请检查网络后重试。"
            }
        }
    }

    private func fetchAllEntities(
        query: String,
        remoteQuery: String,
        force: Bool,
        resolveImage: @escaping @Sendable (String?) -> URL?
    ) async -> (items: [SearchEntityResult], rawCount: Int, total: Int, hadError: Bool) {
        let client = catalogClient
        async let personsResult: Result<CatalogPersonSearchPage, any Error> = {
            do {
                return .success(try await client.searchPersons(remoteQuery, careers: nil, limit: 16, offset: 0, force: force))
            } catch {
                return .failure(error)
            }
        }()
        async let charactersResult: Result<CatalogCharacterSearchPage, any Error> = {
            do {
                return .success(try await client.searchCharacters(remoteQuery, limit: 8, offset: 0, force: force))
            } catch {
                return .failure(error)
            }
        }()

        let (pRes, cRes) = await (personsResult, charactersResult)
        var combined: [SearchEntityResult] = []
        var rawCount = 0
        var total = 0
        var failures = 0

        switch pRes {
        case .success(let page):
            rawCount += page.data.count
            total += page.total
            combined += page.data.map {
                EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage)
            }
        case .failure:
            failures += 1
        }

        switch cRes {
        case .success(let page):
            rawCount += page.data.count
            total += page.total
            combined += page.data.map {
                EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage)
            }
        case .failure:
            failures += 1
        }

        return (combined, rawCount, total, failures == 2)
    }

    private func fetchStudioEntities(
        query: String,
        remoteQuery: String,
        offset: Int,
        force: Bool,
        resolveImage: @escaping @Sendable (String?) -> URL?
    ) async throws -> (items: [SearchEntityResult], rawCount: Int, total: Int, hadError: Bool) {
        let pageSize = 30
        let firstPage = try await catalogClient.searchPersons(
            remoteQuery,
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

    private func rewriteEntityArtwork(_ entity: SearchEntityResult) -> SearchEntityResult {
        guard let url = entity.imageURL,
              let rewritten = bangumiRoutePolicy.imageURL(url.absoluteString),
              rewritten != url else { return entity }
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
            imageURL: rewritten,
            accentHex: entity.accentHex,
            collects: entity.collects,
            matchStrength: entity.matchStrength,
            isCurated: entity.isCurated
        )
    }
}
