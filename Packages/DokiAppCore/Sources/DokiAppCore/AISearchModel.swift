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

public struct AIContextAISearchOutcome: Sendable, Equatable {
    public let items: [AISearchResultItem]
    public let summary: String?
    public let error: String?

    public init(items: [AISearchResultItem], summary: String? = nil, error: String? = nil) {
        self.items = items
        self.summary = summary
        self.error = error
    }
}

public extension AppModel {
    /// Runs AI aggregate semantic search + Bangumi grounding specifically for the
    /// manual AI context picker (subjects & studios only), without mutating the
    /// Search tab's `searchQuery` or `aiSearchResults` state.
    func searchAIContextWithAI(
        query rawQuery: String,
        force: Bool = false
    ) async -> AIContextAISearchOutcome {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return AIContextAISearchOutcome(items: [])
        }
        if !usesFixtures && !ai.isActiveProviderReady && ai.searchExpanderOverride == nil {
            return AIContextAISearchOutcome(
                items: [],
                error: "配置 AI 模型后可自动开启语义联想搜索。"
            )
        }
        do {
            try Task.checkCancellation()
            let expansion: AISearchExpansion
            if usesFixtures && ai.searchExpanderOverride == nil {
                expansion = Self.fixtureAIExpansion(for: query, scope: .all)
            } else {
                expansion = try await ai.expandSearchQuery(
                    query,
                    scope: .all,
                    force: force,
                    preferThinking: false
                )
            }
            try Task.checkCancellation()
            let grounded = await groundAIExpansion(
                expansion,
                scope: .all,
                originalQuery: query,
                force: force
            )
            try Task.checkCancellation()

            var attachable: [AISearchResultItem] = []
            var studioEntities: [SearchEntityResult] = []
            for item in grounded.items {
                switch item.payload {
                case .subject(let subject):
                    catalogSubjects[subject.id] = catalogSubjects[subject.id] ?? subject
                    attachable.append(
                        AISearchResultItem(
                            subject: catalogSubjects[subject.id] ?? subject,
                            reason: item.reason
                        )
                    )
                case .entity(let entity) where entity.isStudio:
                    let enriched = enrichEntityArtworkForAI(entity)
                    studioEntities.append(enriched)
                    attachable.append(AISearchResultItem(entity: enriched, reason: item.reason))
                case .entity:
                    continue
                }
            }
            if !studioEntities.isEmpty {
                resolveStudioLogos(for: studioEntities)
            }
            if attachable.isEmpty,
               grounded.attemptedRemoteLookups > 0,
               grounded.failedRemoteLookups == grounded.attemptedRemoteLookups {
                return AIContextAISearchOutcome(
                    items: [],
                    summary: expansion.summary,
                    error: "AI 联想目录核验暂时失败，可点击重试。"
                )
            }
            return AIContextAISearchOutcome(
                items: attachable,
                summary: expansion.summary,
                error: nil
            )
        } catch is CancellationError {
            return AIContextAISearchOutcome(items: [])
        } catch {
            return AIContextAISearchOutcome(
                items: [],
                error: Self.friendlyAISearchError(error)
            )
        }
    }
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

    /// Runs AI semantic query expansion (fast non-thinking JSON with automatic thinking fallback
    /// on empty candidates) and grounds every candidate against real Doki / Bangumi catalog entries
    /// so the top AI search row only ever displays verified clickable cards.
    func searchWithAI(
        scope: SearchScope,
        revalidate: Bool = false,
        debounce: Bool = true,
        preferThinking: Bool = false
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
                expansion = try await ai.expandSearchQuery(
                    query,
                    scope: scope,
                    force: revalidate,
                    preferThinking: preferThinking
                )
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

            if grounded.items.isEmpty,
               grounded.attemptedRemoteLookups > 0,
               grounded.failedRemoteLookups == grounded.attemptedRemoteLookups {
                aiSearchSummary = expansion.summary
                aiSearchResults = []
                aiSearchError = "目录核验暂时失败，请稍后重试。"
                completedAISearchKey = key
                return
            }

            aiSearchSummary = expansion.summary
            aiSearchResults = grounded.items
            aiSearchError = nil
            completedAISearchKey = key

            let studioEntities = grounded.items.compactMap(\.entity).filter(\.isStudio)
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

    private struct GroundedAIExpansionResult: Sendable {
        let items: [AISearchResultItem]
        let attemptedRemoteLookups: Int
        let failedRemoteLookups: Int
    }

    private func groundAIExpansion(
        _ expansion: AISearchExpansion,
        scope: SearchScope,
        originalQuery: String,
        force: Bool
    ) async -> GroundedAIExpansionResult {
        guard !expansion.candidates.isEmpty else {
            return GroundedAIExpansionResult(items: [], attemptedRemoteLookups: 0, failedRemoteLookups: 0)
        }

        if usesFixtures {
            return GroundedAIExpansionResult(
                items: groundAIExpansionInFixtures(expansion, scope: scope),
                attemptedRemoteLookups: 0,
                failedRemoteLookups: 0
            )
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

        struct CandidateGroundingBatch: Sendable {
            let index: Int
            let outcome: GroundedOutcome
            let attemptedRemoteLookups: Int
            let failedRemoteLookups: Int
        }

        let client = catalogClient
        let rawBatches: [CandidateGroundingBatch] = await withTaskGroup(of: CandidateGroundingBatch.self) { group in
            for (index, candidate) in candidates.enumerated() {
                // Respect single-entity scope filter when user narrowed scope.
                if !Self.candidateMatchesScope(candidate.kind, scope: scope) {
                    continue
                }
                group.addTask {
                    switch candidate.kind {
                    case .subject:
                        var hits: [(CatalogSubject, String?)] = []
                        var attempted = 0
                        var failed = 0
                        for term in candidate.queries {
                            attempted += 1
                            do {
                                let page = try await client.search(term, offset: 0, force: force)
                                let anime = page.data.filter { $0.nsfw != true && ($0.type == nil || $0.type == 2) }
                                if let best = Self.pickBestCatalogSubject(anime, for: term) {
                                    hits.append((best, candidate.reason))
                                    break
                                }
                            } catch is CancellationError {
                                break
                            } catch {
                                failed += 1
                            }
                        }
                        return CandidateGroundingBatch(
                            index: index,
                            outcome: .subjects(hits),
                            attemptedRemoteLookups: attempted,
                            failedRemoteLookups: failed
                        )

                    case .studio:
                        var hits: [(SearchEntityResult, String?)] = []
                        var attempted = 0
                        var failed = 0
                        for term in candidate.queries {
                            let curated = EntitySearchMatcher.localCuratedMatches(for: term, scope: .studios, limit: 2)
                            if let firstCurated = curated.first {
                                hits.append((firstCurated, candidate.reason))
                                break
                            }
                            attempted += 1
                            do {
                                let page = try await client.searchPersons(term, careers: nil, limit: 12, offset: 0, force: force)
                                let mapped = page.data
                                    .map { EntitySearchMatcher.makeResult(from: $0, query: term, resolveImage: resolveImage) }
                                    .filter { $0.matches(scope: .studios) && $0.matchStrength >= 1 }
                                if let top = EntitySearchMatcher.sort(mapped).first {
                                    hits.append((top, candidate.reason))
                                    break
                                }
                            } catch is CancellationError {
                                break
                            } catch {
                                failed += 1
                            }
                        }
                        return CandidateGroundingBatch(
                            index: index,
                            outcome: .entities(hits),
                            attemptedRemoteLookups: attempted,
                            failedRemoteLookups: failed
                        )

                    case .voiceActor:
                        var hits: [(SearchEntityResult, String?)] = []
                        var attempted = 0
                        var failed = 0
                        for term in candidate.queries {
                            attempted += 1
                            do {
                                let page = try await client.searchPersons(term, careers: ["seiyu"], limit: 8, offset: 0, force: force)
                                let mapped = page.data
                                    .map { EntitySearchMatcher.makeResult(from: $0, query: term, resolveImage: resolveImage) }
                                    .filter { $0.matches(scope: .voiceActors) && $0.matchStrength >= 1 }
                                if let top = EntitySearchMatcher.sort(mapped).first {
                                    hits.append((top, candidate.reason))
                                    break
                                }
                            } catch is CancellationError {
                                break
                            } catch {
                                failed += 1
                            }
                            attempted += 1
                            do {
                                let fallback = try await client.searchPersons(term, careers: nil, limit: 8, offset: 0, force: force)
                                let mapped = fallback.data
                                    .map { EntitySearchMatcher.makeResult(from: $0, query: term, resolveImage: resolveImage) }
                                    .filter { ($0.kind == .voiceActor || $0.kind == .staff) && $0.matchStrength >= 1 }
                                if let top = EntitySearchMatcher.sort(mapped).first {
                                    hits.append((top, candidate.reason))
                                    break
                                }
                            } catch is CancellationError {
                                break
                            } catch {
                                failed += 1
                            }
                            let curated = EntitySearchMatcher.localCuratedMatches(for: term, scope: .voiceActors, limit: 1)
                            if let firstCurated = curated.first {
                                hits.append((firstCurated, candidate.reason))
                                break
                            }
                        }
                        return CandidateGroundingBatch(
                            index: index,
                            outcome: .entities(hits),
                            attemptedRemoteLookups: attempted,
                            failedRemoteLookups: failed
                        )

                    case .staff:
                        var hits: [(SearchEntityResult, String?)] = []
                        var attempted = 0
                        var failed = 0
                        for term in candidate.queries {
                            attempted += 1
                            do {
                                let page = try await client.searchPersons(term, careers: SearchScope.staff.personSearchCareers, limit: 8, offset: 0, force: force)
                                let mapped = page.data
                                    .map { EntitySearchMatcher.makeResult(from: $0, query: term, resolveImage: resolveImage) }
                                    .filter { $0.matches(scope: .staff) && $0.matchStrength >= 1 }
                                if let top = EntitySearchMatcher.sort(mapped).first {
                                    hits.append((top, candidate.reason))
                                    break
                                }
                            } catch is CancellationError {
                                break
                            } catch {
                                failed += 1
                            }
                            attempted += 1
                            do {
                                let fallback = try await client.searchPersons(term, careers: nil, limit: 8, offset: 0, force: force)
                                let mapped = fallback.data
                                    .map { EntitySearchMatcher.makeResult(from: $0, query: term, resolveImage: resolveImage) }
                                    .filter { $0.kind != .studio && $0.kind != .character && $0.matchStrength >= 1 }
                                if let top = EntitySearchMatcher.sort(mapped).first {
                                    hits.append((top, candidate.reason))
                                    break
                                }
                            } catch is CancellationError {
                                break
                            } catch {
                                failed += 1
                            }
                            let curated = EntitySearchMatcher.localCuratedMatches(for: term, scope: .staff, limit: 1)
                            if let firstCurated = curated.first {
                                hits.append((firstCurated, candidate.reason))
                                break
                            }
                        }
                        return CandidateGroundingBatch(
                            index: index,
                            outcome: .entities(hits),
                            attemptedRemoteLookups: attempted,
                            failedRemoteLookups: failed
                        )

                    case .character:
                        var hits: [(SearchEntityResult, String?)] = []
                        var attempted = 0
                        var failed = 0
                        for term in candidate.queries {
                            attempted += 1
                            do {
                                let page = try await client.searchCharacters(term, limit: 8, offset: 0, force: force)
                                let mapped = page.data
                                    .map { EntitySearchMatcher.makeResult(from: $0, query: term, resolveImage: resolveImage) }
                                    .filter { $0.matchStrength >= 1 }
                                if let top = EntitySearchMatcher.sort(mapped).first {
                                    hits.append((top, candidate.reason))
                                    break
                                }
                            } catch is CancellationError {
                                break
                            } catch {
                                failed += 1
                            }
                        }
                        return CandidateGroundingBatch(
                            index: index,
                            outcome: .entities(hits),
                            attemptedRemoteLookups: attempted,
                            failedRemoteLookups: failed
                        )
                    }
                }
            }
            var collected: [CandidateGroundingBatch] = []
            for await entry in group {
                collected.append(entry)
            }
            return collected.sorted { $0.index < $1.index }
        }

        // Merge any newly fetched catalog subjects so tapping opens complete details cleanly.
        var fetchedCatalogSubjects: [CatalogSubject] = []
        var totalAttempted = 0
        var totalFailed = 0
        for batch in rawBatches {
            totalAttempted += batch.attemptedRemoteLookups
            totalFailed += batch.failedRemoteLookups
            if case .subjects(let list) = batch.outcome {
                fetchedCatalogSubjects.append(contentsOf: list.map(\.0))
            }
        }
        if !fetchedCatalogSubjects.isEmpty {
            mergeCatalog(fetchedCatalogSubjects)
        }

        var items: [AISearchResultItem] = []
        var seenIDs = Set<String>()
        for batch in rawBatches {
            switch batch.outcome {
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
        return GroundedAIExpansionResult(
            items: items,
            attemptedRemoteLookups: totalAttempted,
            failedRemoteLookups: totalFailed
        )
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
        let scored = subjects.map { item -> (subject: CatalogSubject, tier: SubjectSearch.Tier) in
            let names = [item.name_cn ?? "", item.name] + item.aliases
            let tier = names.map { SubjectSearch.tier(query: query, name: $0) }.max() ?? .none
            return (item, tier)
        }
        guard let best = scored.max(by: { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            return lhs.subject.effectiveAudience < rhs.subject.effectiveAudience
        }), best.tier > .none else {
            return nil
        }
        return best.subject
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
