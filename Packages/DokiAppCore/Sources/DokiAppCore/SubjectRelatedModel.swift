import Foundation
import DokiCore

public enum SubjectShelfKind: String, Hashable, CaseIterable {
    case episodes, stills, series, characters, staff, studios, comments, recommendations
    public var title: String {
        switch self {
        case .episodes: "选集"
        case .stills: "剧照"
        case .series: "系列与多季"
        case .characters: "角色与声优"
        case .staff: "制作人员"
        case .studios: "出品与制作方"
        case .comments: "Bangumi 吐槽"
        case .recommendations: "更多相似番剧"
        }
    }
}

public extension AppModel {
    var selectedNavigationPath: [AppRoute] {
        switch selectedTab {
        case .discover: discoverPath
        case .catalog: catalogPath
        case .library: libraryPath
        case .calendar: calendarPath
        case .search: searchPath
        case .profile: profilePath
        case .settings: settingsPath
        }
    }
    func pushSubjectRoute(_ route: AppRoute) {
        transitionSourceID = nil
        switch selectedTab {
        case .discover: discoverPath.append(route)
        case .catalog: catalogPath.append(route)
        case .library: libraryPath.append(route)
        case .calendar: calendarPath.append(route)
        case .search: searchPath.append(route)
        case .profile: profilePath.append(route)
        case .settings: settingsPath.append(route)
        }
    }
    func series(for id: String) -> [Subject] {
        resolvedSeriesSubjects(for: id, ids: subjectSeries[id]?.ids)
    }
    func seasonSeries(for id: String) -> [Subject] {
        resolvedSeriesSubjects(for: id, ids: subjectSeries[id]?.seasonIDs)
    }
    private func resolvedSeriesSubjects(for id: String, ids: [Int]?) -> [Subject] {
        guard relatedSources[id] == catalogReadIdentity else { return [] }
        let root = subject(id: id)
        return SubjectSeriesPresentation.ordered((ids ?? []).compactMap { numeric in
            numeric == root?.bgmSubjectId ? root : catalogSubjects["bgm-\(numeric)"]
        })
    }
    func directSequel(for subject: Subject) -> Subject? {
        guard relatedSources[subject.id] == catalogReadIdentity,
              let cursor = subjectSeries[subject.id],
              let ids = cursor.sequels[subject.bgmSubjectId], ids.count == 1,
              let id = ids.first, cursor.seasonIDs.contains(id) else { return nil }
        return catalogSubjects["bgm-\(id)"]
    }
    func recommendations(for id: String) -> [Subject] {
        var result: [Subject] = []
        var seenIDs = Set<String>([id])
        if relatedSources[id] == catalogReadIdentity {
            let seriesIDs = Set(subjectSeries[id]?.ids ?? [])
            var seenBGM = Set<Int>()
            let bangumiRecs = ((subjectRecommendations[id]?.items ?? []) + (similarFallbacks[id] ?? []))
                .filter { !seriesIDs.contains($0.id) && seenBGM.insert($0.id).inserted }
                .compactMap { catalogSubjects["bgm-\($0.id)"] }
            for item in bangumiRecs where seenIDs.insert(item.id).inserted {
                result.append(item)
            }
        }
        if result.isEmpty, let fallbackIDs = tmdbFallbackRecommendationIDs[id] {
            for recID in fallbackIDs where seenIDs.insert(recID).inserted {
                if let rec = catalogSubjects[recID] {
                    result.append(rec)
                }
            }
        }
        return result
    }
    private func prepareRelated(_ id: String) {
        if relatedSources[id] != catalogReadIdentity {
            relatedSources[id] = catalogReadIdentity
            subjectSeries[id] = subject(id: id).map { CatalogSeriesCursor(rootID: $0.bgmSubjectId) }
            subjectRecommendations[id] = CatalogRecommendationFeed()
            similarFallbacks[id] = nil
            similarFallbackLoaded.remove(id)
            relatedErrors["series:\(id)"] = nil; relatedErrors["recommendations:\(id)"] = nil
        }
    }
    func loadSeries(_ id: String, more: Bool = false) async {
        if usesFixtures { seedDetailShelves(id); return }
        guard subject(id: id)?.isBangumiBacked == true else { return }
        let source = catalogReadIdentity, key = "series:\(id)"
        guard !loadingRelated.contains(key) || relatedSources[id] != source else { return }
        prepareRelated(id)
        if !more, subjectSeries[id]?.visited.isEmpty == false, relatedErrors[key] == nil { return }
        guard subjectSeries[id]?.hasMore == true else { return }
        let revision = UUID(), client = catalogClient
        relatedRevisions[key] = revision; loadingRelated.insert(key)
        defer { if relatedRevisions[key] == revision { relatedRevisions[key] = nil; loadingRelated.remove(key) } }
        do {
            // Continue the explicit graph in bounded concurrent waves (up to 4 nodes
            // per wave, with each node's subject & relations fetched in parallel).
            // Results are applied in exact cursor priority order so failed nodes stay
            // at the queue head and a retry cannot silently skip a season.
            var prefetched: [Int: Result<(CatalogSubject, [CatalogRelation]), any Error>] = [:]
            var steps = 0
            let maxNodes = 24
            let waveSize = 4
            while steps < maxNodes, let cursor = subjectSeries[id], cursor.hasMore {
                if !more, cursor.ids.count >= maxNodes { break }
                let remainingBudget = maxNodes - steps
                let nextBatch = cursor.peekCandidateIDs(limit: min(waveSize, remainingBudget))
                    .filter { prefetched[$0] == nil }
                if !nextBatch.isEmpty {
                    let wave = await withTaskGroup(
                        of: (Int, Result<(CatalogSubject, [CatalogRelation]), any Error>).self
                    ) { group in
                        for numeric in nextBatch {
                            group.addTask {
                                do {
                                    async let itemTask = client.subject(numeric)
                                    async let relationsTask = client.relations(numeric)
                                    let (item, relations) = try await (itemTask, relationsTask)
                                    return (numeric, .success((item, relations)))
                                } catch {
                                    return (numeric, .failure(error))
                                }
                            }
                        }
                        var collected: [Int: Result<(CatalogSubject, [CatalogRelation]), any Error>] = [:]
                        for await (numeric, outcome) in group {
                            collected[numeric] = outcome
                        }
                        return collected
                    }
                    try Task.checkCancellation()
                    guard catalogReadIdentity == source, relatedRevisions[key] == revision else { return }
                    for (numeric, outcome) in wave {
                        prefetched[numeric] = outcome
                    }
                }
                while steps < maxNodes, let candidate = subjectSeries[id]?.nextCandidate {
                    let numeric: Int
                    switch candidate {
                    case let .main(n), let .extraFilm(n), let .related(n):
                        numeric = n
                    }
                    guard let outcome = prefetched.removeValue(forKey: numeric) else { break }
                    let (item, relations) = try outcome.get()
                    let safe = item.type == 2 && item.nsfw != true
                    let isFilm = item.isFilm
                    if safe { mergeCatalog(item) }
                    switch candidate {
                    case .main:
                        subjectSeries[id]?.accept(numeric, safe: safe, isFilm: isFilm, relations: relations)
                    case .extraFilm:
                        subjectSeries[id]?.acceptExtra(numeric, safe: safe, isFilm: isFilm, relations: relations)
                    case .related:
                        subjectSeries[id]?.acceptRelated(numeric, safe: safe, relations: relations)
                    }
                    steps += 1
                    if !more, (subjectSeries[id]?.ids.count ?? 0) >= maxNodes { break }
                }
            }
            relatedErrors[key] = nil
        } catch is CancellationError {} catch {
            if catalogReadIdentity == source, relatedRevisions[key] == revision { relatedErrors[key] = "系列暂时无法刷新" }
        }
    }
    func loadRecommendations(_ id: String, more: Bool = false) async {
        if usesFixtures { seedDetailShelves(id); return }
        guard let root = subject(id: id), root.isRealCatalog, !root.isDirectSourceOnly else { return }
        if !root.isBangumiBacked || bangumiRoutePolicy.circuitSnapshot.isDegraded {
            if await loadTMDBSecondaryFallbackIfNeeded(id) {
                return
            }
            if !root.isBangumiBacked { return }
        }
        let source = catalogReadIdentity, key = "recommendations:\(id)"
        guard !loadingRelated.contains(key) || relatedSources[id] != source else { return }
        prepareRelated(id)
        if !more, subjectRecommendations[id]?.total != nil, relatedErrors[key] == nil,
           similarFallbackLoaded.contains(id) { return }
        let needsFallback = !similarFallbackLoaded.contains(id)
        guard subjectRecommendations[id]?.hasMore == true || needsFallback else { return }
        let revision = UUID(), client = catalogClient
        relatedRevisions[key] = revision; loadingRelated.insert(key)
        defer { if relatedRevisions[key] == revision { relatedRevisions[key] = nil; loadingRelated.remove(key) } }
        do {
            var anticipatoryFallback: [CatalogSubject]?
            if subjectRecommendations[id]?.hasMore == true {
                if more {
                    let offset = subjectRecommendations[id]?.offset ?? 0
                    let page = try await client.recommendations(root.bgmSubjectId, offset: offset)
                    try Task.checkCancellation()
                    guard catalogReadIdentity == source, relatedRevisions[key] == revision else { return }
                    subjectRecommendations[id, default: .init()].accept(page, at: offset, excluding: root.bgmSubjectId)
                    for item in subjectRecommendations[id]?.items ?? [] { mergeCatalog(item) }
                } else {
                    let firstOffset = subjectRecommendations[id]?.offset ?? 0
                    let firstPage = try await client.recommendations(root.bgmSubjectId, offset: firstOffset)
                    try Task.checkCancellation()
                    guard catalogReadIdentity == source, relatedRevisions[key] == revision else { return }
                    subjectRecommendations[id, default: .init()].accept(firstPage, at: firstOffset, excluding: root.bgmSubjectId)
                    for item in subjectRecommendations[id]?.items ?? [] { mergeCatalog(item) }

                    if recommendations(for: id).count < 12, subjectRecommendations[id]?.hasMore == true {
                        let baseOffset = subjectRecommendations[id]?.offset ?? (firstOffset + 10)
                        let total = subjectRecommendations[id]?.total ?? 0
                        var extraOffsets: [Int] = []
                        if baseOffset < total { extraOffsets.append(baseOffset) }
                        if baseOffset + 10 < total { extraOffsets.append(baseOffset + 10) }

                        let shouldPrefetchFallback = recommendations(for: id).count < 6 && !similarFallbackLoaded.contains(id)
                        let (extraPages, prefetchedFallback) = try await withThrowingTaskGroup(
                            of: (Int?, CatalogRecommendationPage?, [CatalogSubject]?).self
                        ) { group in
                            for pageOffset in extraOffsets {
                                group.addTask {
                                    let page = try await client.recommendations(root.bgmSubjectId, offset: pageOffset)
                                    return (pageOffset, page, nil)
                                }
                            }
                            if shouldPrefetchFallback {
                                let tags = SimilarSubjects.tags(from: root.genres)
                                let excluded = Set(subjectSeries[id]?.ids ?? []).union([root.bgmSubjectId])
                                let rootGenres = root.genres
                                if !tags.isEmpty {
                                    group.addTask {
                                        let page = try? await client.similar(tags: tags, limit: 24)
                                        let ranked = page.map {
                                            SimilarSubjects.rank(candidates: $0.data, excluding: excluded, rootTags: rootGenres)
                                        }
                                        return (nil, nil, ranked)
                                    }
                                }
                            }
                            var pagesByOffset: [Int: CatalogRecommendationPage] = [:]
                            var fallbackResult: [CatalogSubject]?
                            for try await (pageOffset, page, ranked) in group {
                                if let pageOffset, let page {
                                    pagesByOffset[pageOffset] = page
                                } else if let ranked {
                                    fallbackResult = ranked
                                }
                            }
                            return (pagesByOffset, fallbackResult)
                        }
                        try Task.checkCancellation()
                        guard catalogReadIdentity == source, relatedRevisions[key] == revision else { return }
                        for pageOffset in extraOffsets {
                            guard let page = extraPages[pageOffset] else { continue }
                            subjectRecommendations[id, default: .init()].accept(page, at: pageOffset, excluding: root.bgmSubjectId)
                        }
                        for item in subjectRecommendations[id]?.items ?? [] { mergeCatalog(item) }
                        anticipatoryFallback = prefetchedFallback
                    }
                }
            }
            relatedErrors[key] = nil
            if recommendations(for: id).count >= 6 {
                // Editorial recs are enough; remember that so revisits do not
                // re-enter this method just because the tag fallback never ran.
                similarFallbackLoaded.insert(id)
            } else if !similarFallbackLoaded.contains(id) {
                if let anticipatoryFallback {
                    for item in anticipatoryFallback { mergeCatalog(item) }
                    similarFallbacks[id] = anticipatoryFallback
                    similarFallbackLoaded.insert(id)
                } else {
                    await loadSimilarFallback(id, root: root, source: source, revision: revision, key: key)
                }
            }
        } catch is CancellationError {} catch {
            syncBangumiCircuitState()
            if await loadTMDBSecondaryFallbackIfNeeded(id) {
                return
            }
            if catalogReadIdentity == source, relatedRevisions[key] == revision { relatedErrors[key] = "推荐暂时无法刷新" }
        }
    }

    /// Bangumi's editorial recommendations are empty for many new titles. In
    /// that case the shelf falls back to a public same-tag search, ranked by
    /// shared genres and rating. Excludes the current title and its series.
    private func loadSimilarFallback(_ id: String, root: Subject, source: String, revision: UUID, key: String) async {
        guard catalogReadIdentity == source, relatedRevisions[key] == revision,
              similarFallbacks[id] == nil, !similarFallbackLoaded.contains(id) else { return }
        let tags = SimilarSubjects.tags(from: root.genres)
        guard !tags.isEmpty else {
            similarFallbacks[id] = []
            similarFallbackLoaded.insert(id)
            return
        }
        let excluded = Set(subjectSeries[id]?.ids ?? []).union([root.bgmSubjectId])
        do {
            let page = try await catalogClient.similar(tags: tags, limit: 24)
            try Task.checkCancellation()
            guard catalogReadIdentity == source, relatedRevisions[key] == revision else { return }
            let ranked = SimilarSubjects.rank(candidates: page.data, excluding: excluded, rootTags: root.genres)
            for item in ranked { mergeCatalog(item) }
            similarFallbacks[id] = ranked
            similarFallbackLoaded.insert(id)
            relatedErrors[key] = nil
        } catch is CancellationError {
        } catch {
            if recommendations(for: id).isEmpty, catalogReadIdentity == source, relatedRevisions[key] == revision {
                relatedErrors[key] = "相似推荐暂时无法刷新"
            }
        }
    }

    func seedDetailShelves(_ id: String) {
        #if DEBUG
        guard usesFixtures, ProcessInfo.processInfo.arguments.contains("--demo-detail-shelves"),
              relatedSources[id] != catalogReadIdentity, let root = subject(id: id) else { return }
        relatedSources[id] = catalogReadIdentity
        let ids = Array(900001...900040)
        let entries = ids.map { ["subject": ["id": $0, "type": 2, "name": "自造番剧 \($0 - 900000)", "nameCN": "自造番剧 \($0 - 900000)", "nsfw": false] as [String: Any]] }
        var recs = CatalogRecommendationFeed()
        for offset in stride(from: 0, to: entries.count, by: 10) {
            if let data = try? JSONSerialization.data(withJSONObject: ["total": entries.count, "data": Array(entries.dropFirst(offset).prefix(10))]),
               let page = try? JSONDecoder().decode(CatalogRecommendationPage.self, from: data) { recs.accept(page, at: offset, excluding: root.bgmSubjectId) }
        }
        subjectRecommendations[id] = recs
        for item in recs.items {
            var data = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(item.subject()))) as? [String: Any] ?? [:]
            data["posterAsset"] = String(format: "poster-%02d", (item.id - 900001) % 6 + 1)
            if let encoded = try? JSONSerialization.data(withJSONObject: data), let value = try? JSONDecoder().decode(Subject.self, from: encoded) { catalogSubjects[value.id] = value }
        }
        var series = CatalogSeriesCursor(rootID: root.bgmSubjectId)
        let links = ids.prefix(15).map { ["id": $0, "type": 2, "relation": "续集", "name": "自造系列"] as [String: Any] }
        let relations = (try? JSONSerialization.data(withJSONObject: links)).flatMap { try? JSONDecoder().decode([CatalogRelation].self, from: $0) } ?? []
        series.accept(root.bgmSubjectId, safe: true, isFilm: root.isFilm, relations: relations)
        while let next = series.nextID { series.accept(next, safe: true, relations: []) }
        subjectSeries[id] = series
        let credits = (1...24).map { ["id": $0, "name": "自造人物 \($0)", "type": 1, "relation": "测试职责", "actors": [["id": $0, "name": "演示声优 \($0)"]]] as [String: Any] }
        let studioCredits: [[String: Any]] = [
            ["id": 2481, "name": "京都アニメーション", "type": 2, "relation": "动画制作"],
            ["id": 645, "name": "Aniplex", "type": 2, "relation": "製作"],
            ["id": 985, "name": "東宝", "type": 2, "relation": "製作"]
        ]
        if let data = try? JSONSerialization.data(withJSONObject: credits), let value = try? JSONDecoder().decode([CatalogCredit].self, from: data) {
            characterCredits[id] = value
        }
        if let data = try? JSONSerialization.data(withJSONObject: studioCredits + credits), let value = try? JSONDecoder().decode([CatalogCredit].self, from: data) {
            staffCredits[id] = value
        }
        #endif
    }

    func subjectStudios(for subjectID: String) -> [SubjectStudioEntry] {
        let extracted = SubjectStudioExtractor.extract(
            from: staffCredits[subjectID] ?? [],
            fallbackInfoboxStudios: subjectInfoboxStudios[subjectID] ?? [],
            imageURL: { credit in
                let curated = DiscoveryCuration.studio(personID: credit.id)
                    ?? DiscoveryCuration.studio(matchingName: credit.name)
                if let logo = CuratedStudioLogo.url(for: curated?.id) {
                    return logo
                }
                let raw = credit.images?.large ?? credit.images?.medium ?? credit.images?.small
                return raw
                    .flatMap { self.bangumiRoutePolicy.imageURL($0) ?? CatalogSubject.approvedImage($0) }
                    .map { BangumiImageRendition.url($0, width: .card) }
            }
        )
        return extracted.studios.map { entry in
            guard let personID = entry.personID else { return entry }
            if let url = studioLogoOverrides[personID] ?? cachedStudioLogoURL(personID: personID) {
                return entry.replacingImageURL(url)
            }
            return entry
        }
    }

    func subjectPersonalStaff(for subjectID: String) -> [CatalogCredit] {
        let extracted = SubjectStudioExtractor.extract(
            from: staffCredits[subjectID] ?? [],
            fallbackInfoboxStudios: subjectInfoboxStudios[subjectID] ?? []
        )
        return extracted.people
    }

    func studioRoute(for entry: SubjectStudioEntry) -> AppRoute? {
        if let curatedID = entry.curatedStudioID {
            return .discoveryStudio(curatedID)
        }
        if let personID = entry.personID, personID > 0 {
            return .studioPerson(personID: personID, fallbackName: entry.displayName)
        }
        return nil
    }
}
