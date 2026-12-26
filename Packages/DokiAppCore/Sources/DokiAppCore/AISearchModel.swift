import Foundation
import DokiCore
import DokiAI

public struct AISearchResultItem: Identifiable, Hashable, Sendable {
    public enum Payload: Hashable, Sendable {
        case subject(Subject)
        case entity(SearchEntityResult)
    }

    public let id: String
    public let payload: Payload
    public let reason: String?

    public init(subject: Subject, reason: String? = nil) {
        self.id = "ai-subject-\(subject.id)"
        self.payload = .subject(subject)
        self.reason = reason
    }

    public init(entity: SearchEntityResult, reason: String? = nil) {
        self.id = "ai-entity-\(entity.id)"
        self.payload = .entity(entity)
        self.reason = reason
    }

    public var subject: Subject? {
        if case .subject(let s) = payload { return s }
        return nil
    }

    public var entity: SearchEntityResult? {
        if case .entity(let e) = payload { return e }
        return nil
    }
}

public extension AppModel {
    static func aiSearchKey(scope: SearchScope, query: String) -> String {
        "ai|\(scope.rawValue)|\(query.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    var displayedAISearchResults: [AISearchResultItem] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ai.aiSearchEnabled, !trimmed.isEmpty else { return [] }
        let expected = Self.aiSearchKey(scope: searchScope, query: trimmed)
        guard completedAISearchKey == expected else { return [] }
        return aiSearchResults.map { item in
            switch item.payload {
            case .subject(let subject):
                return AISearchResultItem(
                    subject: catalogSubjects[subject.id] ?? subject,
                    reason: item.reason
                )
            case .entity(let entity):
                return AISearchResultItem(
                    entity: enrichEntityArtworkForAI(entity),
                    reason: item.reason
                )
            }
        }
    }

    func resetAISearchState() {
        aiSearchGeneration += 1
        aiSearchResults = []
        aiSearchSummary = nil
        aiSearchError = nil
        isSearchingAI = false
        completedAISearchKey = ""
    }

    /// Runs AI semantic query expansion (fast non-thinking JSON) and grounds every
    /// candidate against real Doki / Bangumi catalog entries so the top AI search row
    /// only ever displays verified clickable cards.
    func searchWithAI(
        scope: SearchScope,
        revalidate: Bool = false,
        debounce: Bool = true
    ) async {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ai.aiSearchEnabled, !query.isEmpty else {
            resetAISearchState()
            return
        }

        let key = Self.aiSearchKey(scope: scope, query: query)
        if !revalidate && completedAISearchKey == key && aiSearchError == nil {
            return
        }

        aiSearchGeneration += 1
        let generation = aiSearchGeneration
        let address = hubURLString
        let readIdentity = catalogReadIdentity

        if !usesFixtures && !ai.isActiveProviderReady && ai.searchExpanderOverride == nil {
            aiSearchResults = []
            aiSearchSummary = nil
            aiSearchError = "请先在看板娘设置中配置 AI 模型或启用端侧模型。"
            isSearchingAI = false
            completedAISearchKey = key
            return
        }

        isSearchingAI = true
        aiSearchError = nil
        defer {
            if aiSearchGeneration == generation {
                isSearchingAI = false
            }
        }

        do {
            if debounce && !revalidate {
                try await Task.sleep(for: .milliseconds(450))
            }
            try Task.checkCancellation()

            let expansion: AISearchExpansion
            if usesFixtures && ai.searchExpanderOverride == nil {
                expansion = Self.fixtureAIExpansion(for: query, scope: scope)
            } else {
                expansion = try await ai.expandSearchQuery(query, scope: scope, force: revalidate)
            }

            try Task.checkCancellation()
            guard address == hubURLString,
                  readIdentity == catalogReadIdentity,
                  aiSearchGeneration == generation,
                  ai.aiSearchEnabled,
                  searchScope == scope,
                  searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else {
                return
            }

            let grounded = await groundAIExpansion(
                expansion,
                scope: scope,
                originalQuery: query,
                force: revalidate
            )

            try Task.checkCancellation()
            guard address == hubURLString,
                  readIdentity == catalogReadIdentity,
                  aiSearchGeneration == generation,
                  ai.aiSearchEnabled,
                  searchScope == scope,
                  searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else {
                return
            }

            aiSearchSummary = expansion.summary
            aiSearchResults = grounded
            aiSearchError = nil
            completedAISearchKey = key

            let studioEntities = grounded.compactMap(\.entity).filter(\.isStudio)
            if !studioEntities.isEmpty {
                resolveStudioLogos(for: studioEntities)
            }
        } catch is CancellationError {
        } catch {
            guard address == hubURLString,
                  readIdentity == catalogReadIdentity,
                  aiSearchGeneration == generation,
                  ai.aiSearchEnabled,
                  searchScope == scope,
                  searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else {
                return
            }
            aiSearchResults = []
            aiSearchSummary = nil
            aiSearchError = Self.friendlyAISearchError(error)
            completedAISearchKey = key
        }
    }

    private func groundAIExpansion(
        _ expansion: AISearchExpansion,
        scope: SearchScope,
        originalQuery: String,
        force: Bool
    ) async -> [AISearchResultItem] {
        guard !expansion.candidates.isEmpty else { return [] }

        if usesFixtures {
            return groundAIExpansionInFixtures(expansion, scope: scope)
        }

        let candidates = Array(expansion.candidates.prefix(AISearchExpanderService.maxCandidates))
        let policy = bangumiRoutePolicy
        let resolveImage: @Sendable (String?) -> URL? = { raw in
            policy.imageURL(raw) ?? CatalogCredit.approvedCreditImage(raw)
        }

        enum GroundedOutcome: Sendable {
            case subjects([(CatalogSubject, String?)])
            case entities([(SearchEntityResult, String?)])
        }

        let client = catalogClient
        let rawOutcomes: [(Int, GroundedOutcome)] = await withTaskGroup(of: (Int, GroundedOutcome).self) { group in
            for (index, candidate) in candidates.enumerated() {
                // Respect single-entity scope filter when user narrowed scope.
                if !Self.candidateMatchesScope(candidate.kind, scope: scope) {
                    continue
                }
                group.addTask {
                    switch candidate.kind {
                    case .subject:
                        var hits: [(CatalogSubject, String?)] = []
                        for term in candidate.queries {
                            if let page = try? await client.search(term, offset: 0, force: force) {
                                let anime = page.data.filter { $0.nsfw != true && ($0.type == nil || $0.type == 2) }
                                if let best = Self.pickBestCatalogSubject(anime, for: term) {
                                    hits.append((best, candidate.reason))
                                    break
                                }
                            }
                        }
                        return (index, .subjects(hits))

                    case .studio:
                        var hits: [(SearchEntityResult, String?)] = []
                        for term in candidate.queries {
                            let curated = EntitySearchMatcher.localCuratedMatches(for: term, scope: .studios, limit: 2)
                            if let firstCurated = curated.first {
                                hits.append((firstCurated, candidate.reason))
                                break
                            }
                            if let page = try? await client.searchPersons(term, careers: nil, limit: 12, offset: 0, force: force) {
                                let mapped = page.data
                                    .map { EntitySearchMatcher.makeResult(from: $0, query: term, resolveImage: resolveImage) }
                                    .filter { $0.matches(scope: .studios) }
                                if let top = EntitySearchMatcher.sort(mapped).first {
                                    hits.append((top, candidate.reason))
                                    break
                                }
                            }
                        }
                        return (index, .entities(hits))

                    case .voiceActor:
                        var hits: [(SearchEntityResult, String?)] = []
                        for term in candidate.queries {
                            if let page = try? await client.searchPersons(term, careers: ["seiyu"], limit: 8, offset: 0, force: force) {
                                let mapped = page.data
                                    .map { EntitySearchMatcher.makeResult(from: $0, query: term, resolveImage: resolveImage) }
                                    .filter { $0.matches(scope: .voiceActors) }
                                if let top = EntitySearchMatcher.sort(mapped).first {
                                    hits.append((top, candidate.reason))
                                    break
                                }
                            }
                            if let fallback = try? await client.searchPersons(term, careers: nil, limit: 8, offset: 0, force: force) {
                                let mapped = fallback.data
                                    .map { EntitySearchMatcher.makeResult(from: $0, query: term, resolveImage: resolveImage) }
                                    .filter { $0.kind == .voiceActor || $0.kind == .staff }
                                if let top = EntitySearchMatcher.sort(mapped).first {
                                    hits.append((top, candidate.reason))
                                    break
                                }
                            }
                            let curated = EntitySearchMatcher.localCuratedMatches(for: term, scope: .voiceActors, limit: 1)
                            if let firstCurated = curated.first {
                                hits.append((firstCurated, candidate.reason))
                                break
                            }
                        }
                        return (index, .entities(hits))

                    case .staff:
                        var hits: [(SearchEntityResult, String?)] = []
                        for term in candidate.queries {
                            if let page = try? await client.searchPersons(term, careers: SearchScope.staff.personSearchCareers, limit: 8, offset: 0, force: force) {
                                let mapped = page.data
                                    .map { EntitySearchMatcher.makeResult(from: $0, query: term, resolveImage: resolveImage) }
                                    .filter { $0.matches(scope: .staff) }
                                if let top = EntitySearchMatcher.sort(mapped).first {
                                    hits.append((top, candidate.reason))
                                    break
                                }
                            }
                            if let fallback = try? await client.searchPersons(term, careers: nil, limit: 8, offset: 0, force: force) {
                                let mapped = fallback.data
                                    .map { EntitySearchMatcher.makeResult(from: $0, query: term, resolveImage: resolveImage) }
                                    .filter { $0.kind != .studio && $0.kind != .character }
                                if let top = EntitySearchMatcher.sort(mapped).first {
                                    hits.append((top, candidate.reason))
                                    break
                                }
                            }
                            let curated = EntitySearchMatcher.localCuratedMatches(for: term, scope: .staff, limit: 1)
                            if let firstCurated = curated.first {
                                hits.append((firstCurated, candidate.reason))
                                break
                            }
                        }
                        return (index, .entities(hits))

                    case .character:
                        var hits: [(SearchEntityResult, String?)] = []
                        for term in candidate.queries {
                            if let page = try? await client.searchCharacters(term, limit: 8, offset: 0, force: force) {
                                let mapped = page.data.map {
                                    EntitySearchMatcher.makeResult(from: $0, query: term, resolveImage: resolveImage)
                                }
                                if let top = EntitySearchMatcher.sort(mapped).first {
                                    hits.append((top, candidate.reason))
                                    break
                                }
                            }
                        }
                        return (index, .entities(hits))
                    }
                }
            }
            var collected: [(Int, GroundedOutcome)] = []
            for await entry in group {
                collected.append(entry)
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        // Merge any newly fetched catalog subjects so tapping opens complete details cleanly.
        var fetchedCatalogSubjects: [CatalogSubject] = []
        for (_, outcome) in rawOutcomes {
            if case .subjects(let list) = outcome {
                fetchedCatalogSubjects.append(contentsOf: list.map(\.0))
            }
        }
        if !fetchedCatalogSubjects.isEmpty {
            mergeCatalog(fetchedCatalogSubjects)
        }

        var items: [AISearchResultItem] = []
        var seenIDs = Set<String>()
        for (_, outcome) in rawOutcomes {
            switch outcome {
            case .subjects(let list):
                for (rawSubject, reason) in list {
                    let sid = "bgm-\(rawSubject.id)"
                    guard let subject = catalogSubjects[sid],
                          seenIDs.insert("subject:\(subject.id)").inserted else { continue }
                    items.append(AISearchResultItem(subject: subject, reason: reason))
                }
            case .entities(let list):
                for (entity, reason) in list {
                    guard seenIDs.insert("entity:\(entity.id)").inserted else { continue }
                    items.append(AISearchResultItem(entity: enrichEntityArtworkForAI(entity), reason: reason))
                }
            }
        }
        return items
    }

    private func groundAIExpansionInFixtures(
        _ expansion: AISearchExpansion,
        scope: SearchScope
    ) -> [AISearchResultItem] {
        var items: [AISearchResultItem] = []
        var seen = Set<String>()
        for candidate in expansion.candidates {
            guard Self.candidateMatchesScope(candidate.kind, scope: scope) else { continue }
            for term in candidate.queries {
                if candidate.kind == .subject {
                    let hits = SubjectSearch.matches(query: term, subjects: library.subjects, limit: 2, includeContains: true)
                    if let first = hits.first, seen.insert("subject:\(first.subject.id)").inserted {
                        items.append(AISearchResultItem(subject: first.subject, reason: candidate.reason))
                        break
                    }
                } else {
                    let entityScope: SearchScope = switch candidate.kind {
                    case .studio: .studios
                    case .voiceActor: .voiceActors
                    case .staff: .staff
                    case .character: .characters
                    case .subject: .all
                    }
                    let hits = library.searchEntities(term, scope: entityScope)
                    if let first = hits.first, seen.insert("entity:\(first.id)").inserted {
                        items.append(AISearchResultItem(entity: enrichEntityArtworkForAI(first), reason: candidate.reason))
                        break
                    }
                }
            }
        }
        return items
    }

    private static func fixtureAIExpansion(for query: String, scope: SearchScope) -> AISearchExpansion {
        let lower = query.lowercased()
        if lower.contains("香菜") || lower.contains("兵库北") {
            return AISearchExpansion(
                summary: "「\(query)」→ 声优 花泽香菜（花澤香菜）",
                candidates: [
                    AISearchCandidate(kind: .voiceActor, queries: ["花泽香菜", "花澤香菜"], reason: "常见昵称")
                ]
            )
        }
        if lower.contains("经费") || lower.contains("飞碟") {
            return AISearchExpansion(
                summary: "「\(query)」→ 动画厂牌 ufotable",
                candidates: [
                    AISearchCandidate(kind: .studio, queries: ["ufotable", "飞碟社"], reason: "厂牌外号")
                ]
            )
        }
        return AISearchExpansion(
            summary: "AI 语义联想 · \(query)",
            candidates: [
                AISearchCandidate(
                    kind: scope == .studios ? .studio : (scope == .voiceActors ? .voiceActor : .subject),
                    queries: [query],
                    reason: "语义匹配"
                )
            ]
        )
    }

    private static func candidateMatchesScope(_ kind: AISearchCandidateKind, scope: SearchScope) -> Bool {
        switch scope {
        case .all: return true
        case .subjects: return kind == .subject
        case .studios: return kind == .studio
        case .voiceActors: return kind == .voiceActor
        case .staff: return kind == .staff
        case .characters: return kind == .character
        }
    }

    private nonisolated static func pickBestCatalogSubject(_ subjects: [CatalogSubject], for query: String) -> CatalogSubject? {
        guard !subjects.isEmpty else { return nil }
        return subjects.max { lhs, rhs in
            let lNames = [lhs.name_cn ?? "", lhs.name] + lhs.aliases
            let rNames = [rhs.name_cn ?? "", rhs.name] + rhs.aliases
            let lTier = lNames.map { SubjectSearch.tier(query: query, name: $0) }.max() ?? .none
            let rTier = rNames.map { SubjectSearch.tier(query: query, name: $0) }.max() ?? .none
            if lTier != rTier { return lTier < rTier }
            return lhs.effectiveAudience < rhs.effectiveAudience
        }
    }

    private func enrichEntityArtworkForAI(_ entity: SearchEntityResult) -> SearchEntityResult {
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

    private static func friendlyAISearchError(_ error: any Error) -> String {
        if let aiErr = error as? AIError {
            return aiErr.localizedDescription
        }
        return "AI 搜索暂时不可用，已为你展示下方常规结果。"
    }
}
