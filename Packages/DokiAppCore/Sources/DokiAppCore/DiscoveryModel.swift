import Foundation
import DokiCore

public struct DiscoverySnapshot: Codable, Sendable {
    public let version: Int
    public let shelves: [DiscoveryShelf]
    public let subjects: [String: Subject]
    public var dailyArtwork: [String: DailyArtworkProof]? = nil
    public var accountScope: String? = nil
}

public extension AppModel {
    var discoveryHomepage: [DiscoveryShelf] {
        // Register exact Observation dependencies before checking the versioned cache.
        _ = usesFixtures
        _ = discoveryShelves.isEmpty
        _ = catalogPopular.isEmpty
        _ = curatedDarkHorseIDs.isEmpty
        _ = catalogSubjects.isEmpty
        _ = followOverrides.isEmpty
        _ = accountCollectionIDs.isEmpty
        _ = accountCollectionTypes.isEmpty
        let version = derivedStateVersion
        if let cached = cachedDiscoveryHomepage, cached.version == version {
            return cached.value
        }
        let shelves = (!usesFixtures && personalInterestProfile().isEmpty)
            ? discoveryShelves.filter { !$0.kind.isPersonal }
            : discoveryShelves
        let featured = usesFixtures ? [] : Set(catalogPopular.prefix(10)).union(curatedDarkHorseIDs)
        let result = DiscoveryPolicy.homepage(shelves, followed: Set(allFollowedSubjects.map(\.id)), featured: featured)
        cachedDiscoveryHomepage = (version, result)
        return result
    }
    var hasDiscoveryFixtures: Bool { usesFixtures && ProcessInfo.processInfo.arguments.contains("--demo-discovery") }
    func restoreDiscovery() {
        guard let data = contentStore.read("discovery") ?? defaults.data(forKey: "doki.discovery.snapshot.v1"),
              let snapshot = try? JSONDecoder().decode(DiscoverySnapshot.self, from: data), snapshot.version == 1 else { return }
        guard !usesFixtures else { return }
        dailyArtworkProofs = snapshot.dailyArtwork ?? [:]
        let dropPersonal = snapshot.accountScope != accountScope || personalInterestProfile().isEmpty
        let restoredShelves = dropPersonal ? snapshot.shelves.filter { !$0.kind.isPersonal } : snapshot.shelves
        for (id, var subject) in snapshot.subjects where catalogSubjects[id] == nil {
            if subject.isRealCatalog {
                subject.followState = resolvedFollowState(for: id)
            } else if let state = followOverrides[id] {
                subject.followState = state
            }
            catalogSubjects[id] = subject
        }
        let freshnessDate = restoredCatalogSnapshotUpdatedAt ?? lastRefresh
        if !DiscoverFreshnessPolicy.isSnapshotFresh(freshnessDate, at: .now) {
            staleDiscoveryShelvesBackup = restoredShelves
            discoveryShelves = []
            isDiscoverFreshnessGating = true
        } else {
            staleDiscoveryShelvesBackup = nil
            discoveryShelves = restoredShelves
        }
    }
    func persistDiscovery() {
        let retainedShelves: [DiscoveryShelf]
        if let pending = pendingDiscoveryShelves {
            retainedShelves = pending
        } else if isDiscoverFreshnessGating, discoveryShelves.isEmpty, let backup = staleDiscoveryShelvesBackup {
            retainedShelves = backup
        } else {
            retainedShelves = discoveryShelves
        }
        let ids = Set(retainedShelves.flatMap { $0.picks.map(\.subjectID) })
        let snapshot = DiscoverySnapshot(version: 1, shelves: retainedShelves, subjects: catalogSubjects.filter { ids.contains($0.key) }, dailyArtwork: dailyArtworkProofs, accountScope: accountScope)
        contentStore.write(snapshot, key: "discovery")
        defaults.removeObject(forKey: "doki.discovery.snapshot.v1")
    }
    func refreshDiscovery(force: Bool = false, publishImmediately: Bool = false) async {
        if usesFixtures {
            if hasDiscoveryFixtures { installDiscoveryFixtures() }
            return
        }
        let source = catalogReadIdentity
        guard !discoveryLoading || discoveryLoadingSource != source else {
            await refreshPersonalDiscovery(force: force)
            return
        }
        guard hubURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || configuredHubURL != nil else { return }
        let now = Date.now, day = DiscoveryPolicy.day(now)
        let kinds = DiscoveryKind.allCases.filter { kind in
            kind.isEditorialSearch && (force || !discoveryShelves.contains { $0.kind == kind && $0.day == day && $0.picks.count >= 12 })
        }
        guard !kinds.isEmpty else {
            await refreshPersonalDiscovery(force: force)
            await refreshDiscoveryCuration(includeExtended: false)
            return
        }
        discoveryGeneration += 1
        let generation = discoveryGeneration, address = hubURLString
        discoveryLoading = true
        discoveryLoadingSource = source
        defer { if generation == discoveryGeneration { discoveryLoading = false } }
        // Personal shelf can fill in parallel; never waits for every editorial row.
        let personalTask = Task { @MainActor [weak self] in
            await self?.refreshPersonalDiscovery(force: force)
        }
        var startedDailyArtwork = false
        func startDailyArtworkIfNeeded() {
            guard !startedDailyArtwork else { return }
            startedDailyArtwork = true
            Task { @MainActor [weak self] in
                guard let self, self.discoveryGeneration == generation else { return }
                await self.refreshDailyArtwork()
            }
        }
        let client = catalogClient
        var failures: [String] = []
        var next = pendingDiscoveryShelves ?? discoveryShelves
        // Two shelves at a time, three enrichment requests each. Never fan out
        // an unbounded catalog crawl or delay the independent homepage hero.
        // Empty / today-only walls publish each batch so the first shelf paints early.
        for start in stride(from: 0, to: kinds.count, by: 2) {
            let results = await withTaskGroup(of: (DiscoveryKind, DiscoveryBatch?).self) { group in
                for kind in kinds.dropFirst(start).prefix(2) {
                    group.addTask { (kind, try? await client.discoveryShelf(kind, at: now)) }
                }
                var result: [(DiscoveryKind, DiscoveryBatch?)] = []
                for await value in group { result.append(value) }
                return result
            }
            guard !Task.isCancelled, generation == discoveryGeneration, address == hubURLString, source == catalogReadIdentity else { return }
            var batchSucceeded = false
            for (kind, batch) in results {
                guard let batch else { failures.append(kind.title); continue }
                batchSucceeded = true
                mergeCatalog(batch.subjects)
                next.removeAll { $0.kind == batch.shelf.kind }
                next.append(batch.shelf)
            }
            guard batchSucceeded else { continue }
            next.removeAll { $0.kind == .today }
            if let today = makeDiscoveryTodayShelf() { next.append(today) }
            next = shelvesRetainingPersonal(next)
            if discoveryShelves.allSatisfy({ $0.kind == .today || $0.kind.isPersonal })
                || (publishImmediately && !discoverBrowsingShelf && discoverPath.isEmpty) {
                publishDiscovery(next)
                persistDiscovery(); persistCatalog()
            } else {
                pendingDiscoveryShelves = next
            }
            // Start daily dual-image proof only after the first editorial shelves
            // have been published so cold-start posters paint without contention.
            startDailyArtworkIfNeeded()
        }
        startDailyArtworkIfNeeded()
        discoveryError = failures.isEmpty ? nil : "部分栏目暂时无法刷新，已保留原有内容。"
        if !discoveryShelves.allSatisfy({ $0.kind == .today || $0.kind.isPersonal }) {
            persistDiscovery(); persistCatalog()
        }
        _ = await personalTask.result
        await refreshDiscoveryCuration(includeExtended: false)
    }

    func personalTitle(for id: String) -> String {
        catalogSubjects[id]?.title ?? library.subject(id: id)?.title ?? id
    }

    func personalRows(matching types: Set<Int>, states: Set<Subject.FollowState>) -> [(id: String, title: String)] {
        var ids: [String] = []
        var seen = Set<String>()
        for entry in progress.recent {
            let id = entry.subjectID
            let type = accountCollectionTypes[id]
            let state = followOverrides[id]
            let ok = (type.map { types.contains($0) } ?? false)
                || (state.map { states.contains($0) } ?? false)
            guard ok, seen.insert(id).inserted else { continue }
            ids.append(id)
        }
        for (id, type) in accountCollectionTypes where types.contains(type) {
            guard seen.insert(id).inserted else { continue }
            ids.append(id)
        }
        for (id, state) in followOverrides where states.contains(state) {
            guard seen.insert(id).inserted else { continue }
            ids.append(id)
        }
        return ids.map { ($0, personalTitle(for: $0)) }
    }

    /// Local InterestProfile from full collections (subject community tags + vote counts + rates + recency).
    func personalInterestProfile() -> InterestProfile {
        _ = accountCollectionTypes.isEmpty
        _ = accountCollectionRates.isEmpty
        _ = accountCollectionTags.isEmpty
        _ = accountSubjectTags.isEmpty
        _ = accountCollectionUpdatedAt.isEmpty
        _ = followOverrides.isEmpty
        _ = catalogSubjects.isEmpty
        _ = library.subjects.isEmpty
        let version = derivedStateVersion
        if let cached = cachedPersonalInterestProfile, cached.version == version {
            return cached.value
        }
        func input(id: String, type: Int) -> InterestCollectionInput {
            let subject = catalogSubjects[id] ?? library.subject(id: id)
            let subjectTagObjs = accountSubjectTags[id] ?? []
            var counts: [String: Int] = [:]
            var combinedTags: [String] = []
            var seen = Set<String>()
            for tag in subjectTagObjs {
                if seen.insert(tag.name).inserted {
                    combinedTags.append(tag.name)
                }
                if let count = tag.count, count > 0 {
                    counts[tag.name] = max(counts[tag.name] ?? 0, count)
                }
            }
            for userTag in accountCollectionTags[id] ?? [] {
                if seen.insert(userTag).inserted {
                    combinedTags.append(userTag)
                }
                // User's explicit manual tag gets high confidence if subject counts exist.
                if let maxCount = counts.values.max(), counts[userTag] == nil {
                    counts[userTag] = maxCount
                }
            }
            if combinedTags.isEmpty {
                combinedTags = subject?.genres ?? []
            }
            return InterestCollectionInput(
                subjectID: id,
                title: personalTitle(for: id),
                collectionType: type,
                rate: accountCollectionRates[id] ?? 0,
                tags: combinedTags,
                tagCounts: counts,
                audience: subject?.statistics?.ratingCount ?? 0,
                updatedAt: accountCollectionUpdatedAt[id]
            )
        }
        var inputs: [InterestCollectionInput] = []
        var seen = Set<String>()
        for (id, type) in accountCollectionTypes {
            guard seen.insert(id).inserted else { continue }
            inputs.append(input(id: id, type: type))
        }
        for (id, state) in followOverrides {
            guard seen.insert(id).inserted else { continue }
            inputs.append(input(id: id, type: Self.collectionType(for: state)))
        }
        let computed = InterestProfile.compute(inputs)
        cachedPersonalInterestProfile = (version, computed)
        return computed
    }

    /// Series keys already owned via collections (block sequels of owned works).
    func personalOwnedSeriesKeys() -> Set<String> {
        var keys = Set<String>()
        for id in accountCollectionTypes.keys {
            let title = personalTitle(for: id)
            let key = PersonalDiscovery.seriesKey(title)
            if !key.isEmpty { keys.insert(key) }
        }
        for id in followOverrides.keys {
            let key = PersonalDiscovery.seriesKey(personalTitle(for: id))
            if !key.isEmpty { keys.insert(key) }
        }
        return keys
    }

    /// Hard: seeds + every collection type. Soft: unused (fill-back only if caller demotes).
    func personalDiscoveryExclusion(seedIDs: [String], demoteCompleted: Bool = false) -> (hard: Set<String>, soft: Set<String>) {
        var hard = Set(seedIDs)
        var soft = Set<String>()
        for (id, type) in accountCollectionTypes {
            hard.insert(id)
            if demoteCompleted, type == 2 { soft.insert(id) }
        }
        for (id, _) in followOverrides {
            hard.insert(id)
        }
        for id in catalogPopular.prefix(8) {
            hard.insert(id)
        }
        return (hard, soft)
    }

    func shelvesRetainingPersonal(_ shelves: [DiscoveryShelf]) -> [DiscoveryShelf] {
        let source = pendingDiscoveryShelves ?? discoveryShelves
        let personal = Dictionary(uniqueKeysWithValues: source.filter(\.kind.isPersonal).map { ($0.kind, $0) })
        var next = shelves.filter { !$0.kind.isPersonal }
        for kind in PersonalDiscovery.personalKinds {
            if let shelf = personal[kind] ?? shelves.first(where: { $0.kind == kind }) {
                next.append(shelf)
            }
        }
        return next
    }

    func applyPersonalDiscoveryShelves(_ shelves: [DiscoveryShelf]) {
        let byKind = Dictionary(uniqueKeysWithValues: shelves.map { ($0.kind, $0) })
        func updated(_ current: [DiscoveryShelf]) -> [DiscoveryShelf] {
            var next = current.filter { !$0.kind.isPersonal }
            for kind in PersonalDiscovery.personalKinds {
                if let shelf = byKind[kind] { next.append(shelf) }
            }
            return next
        }
        if discoverBrowsingShelf || !discoverPath.isEmpty {
            pendingDiscoveryShelves = updated(pendingDiscoveryShelves ?? discoveryShelves)
        } else if let pending = pendingDiscoveryShelves {
            pendingDiscoveryShelves = updated(pending)
            discoveryShelves = updated(discoveryShelves)
        } else {
            discoveryShelves = updated(discoveryShelves)
        }
    }

    private struct SeedContext: Sendable {
        let seed: InterestProfile.Seed
        let tags: [CatalogSubject.Tag]
        let metaTags: [String]
        let title: String
        let originalTitle: String
        let platform: String
        let isSequel: Bool
    }

    private func seedContext(for seed: InterestProfile.Seed, client: CatalogClient) async -> SeedContext {
        let cachedSubject = catalogSubjects[seed.subjectID] ?? library.subject(id: seed.subjectID)
        var tagObjs = accountSubjectTags[seed.subjectID] ?? []
        var metaTags = accountSubjectMetaTags[seed.subjectID] ?? []
        var title = cachedSubject?.title ?? seed.title
        var origTitle = cachedSubject?.originalTitle ?? seed.title
        var platform = cachedSubject?.season ?? ""

        let hasVoteCounts = tagObjs.contains { ($0.count ?? 0) > 0 }
        if (!hasVoteCounts || metaTags.isEmpty), let bgmID = seed.bgmID,
           let detail = try? await client.subject(bgmID) {
            if let fetchedTags = detail.tags, !fetchedTags.isEmpty {
                tagObjs = fetchedTags
                accountSubjectTags[seed.subjectID] = fetchedTags
            }
            if let fetchedMeta = detail.meta_tags, !fetchedMeta.isEmpty {
                metaTags = fetchedMeta
                accountSubjectMetaTags[seed.subjectID] = fetchedMeta
            }
            if let cn = detail.name_cn, !cn.isEmpty { title = cn } else { title = detail.name }
            origTitle = detail.name
            if let plat = detail.platform, !plat.isEmpty { platform = plat }
        }

        if tagObjs.isEmpty {
            let fallbackNames = (accountCollectionTags[seed.subjectID] ?? [])
                + (cachedSubject?.genres ?? [])
            tagObjs = fallbackNames.map { CatalogSubject.Tag(name: $0, count: nil) }
        }
        let isSequel = PersonalDiscovery.isSequelTitle(title) || PersonalDiscovery.isSequelTitle(origTitle)
        return SeedContext(
            seed: seed,
            tags: tagObjs,
            metaTags: metaTags,
            title: title,
            originalTitle: origTitle,
            platform: platform,
            isSequel: isSequel
        )
    }

    /// Strict per-seed recall: multi-query tag-vector search + quality-gated /recs. Never borrows across seeds.
    private func personalHitsForSeed(
        _ seed: InterestProfile.Seed,
        profile: InterestProfile,
        excludeBgm: Set<Int>,
        client: CatalogClient
    ) async -> [PersonalDiscoveryHit] {
        let ctx = await seedContext(for: seed, client: client)
        let seedVector = PersonalDiscovery.tagVector(
            from: ctx.tags,
            title: ctx.title,
            originalTitle: ctx.originalTitle,
            allowCreators: true
        )
        let seedThemeVector = PersonalDiscovery.tagVector(
            from: ctx.tags,
            title: ctx.title,
            originalTitle: ctx.originalTitle,
            allowCreators: false
        )
        let themeTerms = seedThemeVector.sorted { $0.value > $1.value }.map(\.key)
        let allTerms = seedVector.sorted { $0.value > $1.value }.map(\.key)
        let seedTagNames = Set(ctx.tags.map(\.name))
        let formatMetaTags: Set<String> = ["剧场版", "映画", "Movie", "OVA", "OAD", "TV", "WEB"]
        let canonicalMeta = ctx.metaTags.filter {
            !PersonalDiscovery.regionTags.contains($0)
                && !InterestProfile.sourceTags.contains($0)
                && !formatMetaTags.contains($0)
        }
        let isMovieSeed = ["剧场版", "映画", "Movie"].contains(ctx.platform) || ctx.metaTags.contains("剧场版")
        let dislikedSet = Set(profile.dislikedTags.map(\.name))

        var relatedIDs: Set<Int> = []
        if let bgmID = seed.bgmID {
            relatedIDs.insert(bgmID)
            let seriesRelations: Set<String> = [
                "前传", "续集", "续篇", "番外篇", "总集篇", "不同演绎", "不同版本", "前篇", "后篇"
            ]
            if let relations = try? await client.relations(bgmID) {
                for rel in relations where rel.type == 2 && rel.id > 0 && seriesRelations.contains(rel.relation) {
                    relatedIDs.insert(rel.id)
                }
            }
        }
        let hardExclude = excludeBgm.union(relatedIDs)

        async let recsTask: [(CatalogSubject, Double)] = {
            guard let bgmID = seed.bgmID,
                  let page = try? await client.recommendations(bgmID) else { return [] }
            let seedThemeKeys = Set(seedThemeVector.keys)
            let seedMetaSet = Set(canonicalMeta)
            return page.data.compactMap { entry -> (CatalogSubject, Double)? in
                let simScore = entry.sim ?? 0
                guard simScore >= 2 else { return nil }
                let subject = entry.subject.catalogSubject
                guard subject.id > 0, subject.type == 2, subject.nsfw != true,
                      !hardExclude.contains(subject.id) else { return nil }
                let candTags = Set(InterestProfile.interestTags(from: (subject.tags ?? []).map(\.name)))
                let sharesTheme = !seedThemeKeys.isDisjoint(with: candTags)
                let sharesMeta = !seedMetaSet.isEmpty && !seedMetaSet.isDisjoint(with: Set(subject.meta_tags ?? []))
                guard sharesTheme || sharesMeta else { return nil }
                return (subject, simScore)
            }
        }()

        async let searchTask: [CatalogSubject] = {
            var queries: [DiscoveryQuery] = []
            let ratingFloor = ">=7.0"
            let countFloor = ">=250"
            if themeTerms.count >= 2 {
                queries.append(DiscoveryQuery(sort: "heat", filter: .init(
                    type: [2], nsfw: false, rating: [ratingFloor], rating_count: [countFloor],
                    tag: [themeTerms[0], themeTerms[1]]
                )))
            } else if let first = allTerms.first {
                queries.append(DiscoveryQuery(sort: "heat", filter: .init(
                    type: [2], nsfw: false, rating: [ratingFloor], rating_count: [countFloor],
                    tag: [first]
                )))
            }
            if let top1 = themeTerms.first ?? allTerms.first {
                var meta: [String] = []
                if isMovieSeed { meta.append("剧场版") }
                for m in canonicalMeta where !meta.contains(m) && meta.count < 2 {
                    meta.append(m)
                }
                if !meta.isEmpty {
                    queries.append(DiscoveryQuery(sort: "heat", filter: .init(
                        type: [2], nsfw: false, rating: [ratingFloor], rating_count: [countFloor],
                        tag: [top1], meta_tags: meta
                    )))
                }
            }
            // Pure genre-based meta_tags query ensures seeds led by a director tag (e.g. 新海誠)
            // still recall same-genre films/series from other directors.
            if !canonicalMeta.isEmpty {
                var pureMeta: [String] = isMovieSeed ? ["剧场版"] : []
                for m in canonicalMeta where !pureMeta.contains(m) && pureMeta.count < (isMovieSeed ? 3 : 2) {
                    pureMeta.append(m)
                }
                if !pureMeta.isEmpty {
                    queries.append(DiscoveryQuery(sort: "heat", filter: .init(
                        type: [2], nsfw: false, rating: [ratingFloor], rating_count: [countFloor],
                        meta_tags: pureMeta
                    )))
                }
            }
            if themeTerms.count >= 3 {
                queries.append(DiscoveryQuery(sort: "heat", filter: .init(
                    type: [2], nsfw: false, rating: [ratingFloor], rating_count: [countFloor],
                    tag: [themeTerms[0], themeTerms[2]]
                )))
            }

            guard !queries.isEmpty else { return [] }
            return await withTaskGroup(of: [CatalogSubject].self) { group in
                for query in queries {
                    group.addTask {
                        (try? await client.discoverySearch(query, offset: 0, limit: 50))?.data ?? []
                    }
                }
                var all: [CatalogSubject] = []
                for await chunk in group { all.append(contentsOf: chunk) }
                return all
            }
        }()

        let recs = await recsTask
        let searchCandidates = await searchTask

        var mergedByID: [Int: PersonalDiscoveryHit] = [:]
        let coreTopTwo = Set(themeTerms.prefix(2))
        func scoreHit(subject: CatalogSubject, fromTagFill: Bool, recSim: Double?) -> PersonalDiscoveryHit? {
            guard subject.id > 0, subject.type == nil || subject.type == 2, subject.nsfw != true,
                  !hardExclude.contains(subject.id) else { return nil }
            let name = subject.name_cn?.isEmpty == false ? subject.name_cn! : subject.name
            if !ctx.isSequel, (PersonalDiscovery.isSequelTitle(name) || PersonalDiscovery.isSequelTitle(subject.name)) {
                return nil
            }
            let candTags = subject.tags ?? (subject.meta_tags ?? []).map { CatalogSubject.Tag(name: $0, count: nil) }
            let candVector = PersonalDiscovery.tagVector(
                from: candTags, title: name, originalTitle: subject.name, allowCreators: true
            )
            let candThemeVector = PersonalDiscovery.tagVector(
                from: candTags, title: name, originalTitle: subject.name, allowCreators: false
            )
            let themeSim = PersonalDiscovery.cosineSimilarity(seedThemeVector, candThemeVector)
            let fullSim = PersonalDiscovery.cosineSimilarity(seedVector, candVector)
            let rawSim = seedThemeVector.isEmpty ? fullSim : (themeSim * 0.75 + fullSim * 0.25)

            let baseSim: Double
            if let recSim {
                let hasVoteCounts = candTags.contains { ($0.count ?? 0) > 0 }
                let sharesCoreTop = !coreTopTwo.isEmpty && !coreTopTwo.isDisjoint(with: Set(candThemeVector.keys))
                guard rawSim >= 0.20 || sharesCoreTop else { return nil }
                if hasVoteCounts {
                    baseSim = min(1.0, rawSim + min(0.15, recSim * 0.02))
                } else {
                    // /p1/recs omits vote counts and air_date; cap uncounted similarity so real search matches outrank weak /recs.
                    baseSim = min(0.42, 0.22 + min(0.16, recSim * 0.02))
                }
            } else {
                guard rawSim >= PersonalDiscovery.minSeedSimilarity else { return nil }
                baseSim = rawSim
            }

            let candTagSet = Set(candTags.map(\.name))
            let tonePenalty = PersonalDiscovery.toneMismatchPenalty(seedTags: seedTagNames, candidateTags: candTagSet)
            let dislikePenalty = (!dislikedSet.isEmpty && !dislikedSet.isDisjoint(with: Set(candThemeVector.keys))) ? 0.45 : 1.0
            let adjusted = max(0.01, min(1.0, baseSim * tonePenalty * dislikePenalty))
            return PersonalDiscoveryHit(
                subject: subject,
                seedSubjectID: seed.subjectID,
                seedTitle: ctx.title,
                fromTagFill: fromTagFill,
                similarity: adjusted,
                recSim: recSim
            )
        }

        for (subject, recSim) in recs {
            if let hit = scoreHit(subject: subject, fromTagFill: false, recSim: recSim) {
                mergedByID[subject.id] = hit
            }
        }
        for subject in searchCandidates {
            if mergedByID[subject.id] != nil { continue }
            if let hit = scoreHit(subject: subject, fromTagFill: true, recSim: nil) {
                mergedByID[subject.id] = hit
            }
        }
        return mergedByID.values.sorted {
            if $0.similarity != $1.similarity { return $0.similarity > $1.similarity }
            let lScore = $0.subject.effectiveScore ?? 0
            let rScore = $1.subject.effectiveScore ?? 0
            if lScore != rScore { return lScore > rScore }
            return $0.subject.id < $1.subject.id
        }
    }

    /// Taste-authentic completed 1–26 episode binge picks («一口气刷完 · 你的菜»). Never pads with unrelated top-rated.
    private func personalBingeHits(
        profile: InterestProfile,
        excluding excludeBgm: Set<Int>,
        client: CatalogClient,
        now: Date = .now
    ) async -> [PersonalDiscoveryHit] {
        let tasteTags = profile.likedTags
            .map(\.name)
            .filter { !InterestProfile.sourceTags.contains($0) }
        guard !tasteTags.isEmpty else { return [] }
        let cutoff = DiscoveryPolicy.day(
            DiscoveryPolicy.calendar.date(byAdding: .day, value: -90, to: now) ?? now
        )
        var queries: [DiscoveryQuery] = []
        if tasteTags.count >= 2 {
            queries.append(DiscoveryQuery(sort: "rank", filter: .init(
                type: [2], nsfw: false, air_date: ["<=\(cutoff)"],
                rating: [">=7.3"], rating_count: [">=300"], tag: [tasteTags[0], tasteTags[1]]
            )))
        }
        queries.append(DiscoveryQuery(sort: "heat", filter: .init(
            type: [2], nsfw: false, air_date: ["<=\(cutoff)"],
            rating: [">=7.3"], rating_count: [">=300"], tag: [tasteTags[0]]
        )))
        if tasteTags.count >= 3 {
            queries.append(DiscoveryQuery(sort: "rank", filter: .init(
                type: [2], nsfw: false, air_date: ["<=\(cutoff)"],
                rating: [">=7.3"], rating_count: [">=300"], tag: [tasteTags[1], tasteTags[2]]
            )))
        } else if tasteTags.count >= 2 {
            queries.append(DiscoveryQuery(sort: "heat", filter: .init(
                type: [2], nsfw: false, air_date: ["<=\(cutoff)"],
                rating: [">=7.3"], rating_count: [">=300"], tag: [tasteTags[1]]
            )))
        }

        let pages = await withTaskGroup(of: [CatalogSubject].self) { group in
            for query in queries {
                group.addTask {
                    (try? await client.discoverySearch(query, offset: 0, limit: 60))?.data ?? []
                }
            }
            var collected: [CatalogSubject] = []
            for await chunk in group { collected.append(contentsOf: chunk) }
            return collected
        }

        var byID: [Int: (subject: CatalogSubject, score: Double)] = [:]
        for item in pages {
            guard !excludeBgm.contains(item.id),
                  byID[item.id] == nil,
                  PersonalDiscovery.isBingeEligible(item, at: now) else { continue }
            let taste = profile.tasteMatchScore(
                tags: item.tags ?? [],
                fallbackTags: item.meta_tags ?? []
            )
            guard taste > 0 else { continue }
            let combined = min(1.0, taste * PersonalDiscovery.bingeLengthWeight(item) * (DiscoveryPolicy.quality(item) / 8.5))
            byID[item.id] = (item, combined)
        }
        return byID.values
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return $0.subject.id < $1.subject.id
            }
            .prefix(PersonalDiscovery.detailPoolLimit * 2)
            .map {
                PersonalDiscoveryHit(
                    subject: $0.subject,
                    seedSubjectID: "bingeTaste",
                    seedTitle: tasteTags.first ?? "你的口味",
                    fromTagFill: true,
                    similarity: $0.score
                )
            }
    }

    private func personalTagHits(
        tags: [String],
        seedLabel: String,
        excluding: Set<Int>,
        client: CatalogClient,
        profile: InterestProfile? = nil,
        minimumScore: Double = SimilarSubjects.minimumScore,
        sort: String = "heat"
    ) async -> [PersonalDiscoveryHit] {
        let cleaned = InterestProfile.interestTags(from: tags)
        guard !cleaned.isEmpty else { return [] }
        let page = try? await client.discoverySearch(
            DiscoveryQuery(sort: sort, filter: .init(
                type: [2], nsfw: false,
                rating: [">=\(String(format: "%.1f", minimumScore))"],
                rating_count: [">=\(SimilarSubjects.minimumCount)"],
                tag: Array(cleaned.prefix(2))
            )),
            offset: 0, limit: 80
        )
        guard let page else { return [] }
        let dislikedSet = Set(profile?.dislikedTags.map(\.name) ?? [])
        let filtered = page.data.filter { subject in
            guard !excluding.contains(subject.id) else { return false }
            if !dislikedSet.isEmpty {
                let topTags = Set(PersonalDiscovery.tagVector(from: subject.tags ?? []).keys)
                if !topTags.isDisjoint(with: dislikedSet) { return false }
            }
            return true
        }
        let ranked = SimilarSubjects.rank(
            candidates: filtered, excluding: excluding,
            rootTags: cleaned,
            minimumScore: minimumScore, limit: PersonalDiscovery.detailPoolLimit * 2
        )
        return ranked.map {
            PersonalDiscoveryHit(
                subject: $0, seedSubjectID: seedLabel,
                seedTitle: cleaned.first ?? seedLabel, fromTagFill: true
            )
        }
    }

    private func personalSeasonHits(
        profile: InterestProfile,
        excluding: Set<Int>,
        preferredRegions: Set<String>,
        client: CatalogClient
    ) async -> (title: String, hits: [PersonalDiscoveryHit]) {
        let query = DiscoveryPolicy.query(.season, at: .now)
        let page = try? await client.discoverySearch(query, offset: 0, limit: 80)
        let candidates = page?.data ?? []
        let fallbackIDs = (discoveryShelves.first(where: { $0.kind == .season })?.picks.map(\.subjectID) ?? catalogPicks)
        let fromHome: [CatalogSubject] = fallbackIDs.compactMap { id in
            guard let subject = catalogSubjects[id], let bgm = Int(id.dropFirst(4)) else { return nil }
            return try? JSONDecoder().decode(
                CatalogSubject.self,
                from: JSONSerialization.data(withJSONObject: [
                    "id": bgm, "type": 2, "nsfw": false,
                    "name": subject.originalTitle.isEmpty ? subject.title : subject.originalTitle,
                    "name_cn": subject.title, "date": subject.airDate ?? "",
                    "platform": subject.season,
                    "tags": subject.genres.map { ["name": $0] },
                    "rating": ["score": subject.rating ?? 0, "total": subject.statistics?.ratingCount ?? 0]
                ] as [String: Any])
            )
        }
        let pool = candidates.isEmpty ? fromHome : candidates
        let liked = pool.compactMap { subject -> (CatalogSubject, Double)? in
            guard !excluding.contains(subject.id) else { return nil }
            let taste = profile.tasteMatchScore(
                tags: subject.tags ?? [],
                fallbackTags: subject.meta_tags ?? []
            )
            guard taste > 0 else { return nil }
            let regionSoft: Double
            if preferredRegions.isEmpty {
                regionSoft = 1.0
            } else {
                let regions = PersonalDiscovery.subjectRegions(subject)
                if regions.isEmpty { regionSoft = 0.88 }
                else if !regions.isDisjoint(with: preferredRegions) { regionSoft = 1.0 }
                else { regionSoft = 0.55 }
            }
            let score = taste * PersonalDiscovery.dropWeight(subject) * regionSoft
            return (subject, score)
        }.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return $0.0.id < $1.0.id
        }
        guard liked.count >= PersonalDiscovery.minimumPicks else {
            // Never label zero-taste fallback as「本季与你合拍」.
            return ("", [])
        }
        let hits = liked.prefix(PersonalDiscovery.detailPoolLimit * 2).map {
            PersonalDiscoveryHit(
                subject: $0.0,
                seedSubjectID: "season",
                seedTitle: DiscoveryKind.seasonTaste.title,
                fromTagFill: true,
                similarity: min(1.0, $0.1)
            )
        }
        return (DiscoveryKind.seasonTaste.title, Array(hits))
    }

    /// InterestProfile-driven shelves with cross-shelf / series dedupe.
    func refreshPersonalDiscovery(force: Bool = false) async {
        if usesFixtures { return }
        let profile = personalInterestProfile()
        let day = DiscoveryPolicy.day(.now)
        let existingPersonal = (pendingDiscoveryShelves ?? discoveryShelves).filter(\.kind.isPersonal)
        // `force` only rebuilds the current rows; rotation requires a genuine
        // foreground entry and the cooldown window, so account/TTL refreshes
        // cannot silently turn into「换一批」.
        let rotate = personalSeedNeedsRotate && personalRotationIsDue()
        if rotate {
            personalSeedNeedsRotate = false
            personalRowSalt &+= 1
            notePersonalRotation()
        }
        var history = personalSeedHistory
        let displaySeeds: [InterestProfile.Seed]
        if profile.isEmpty {
            displaySeeds = []
        } else if rotate {
            displaySeeds = PersonalDiscovery.pickSeedRows(
                from: profile.seeds,
                history: &history,
                tagsFor: { accountSubjectTags[$0]?.map(\.name) ?? accountCollectionTags[$0] ?? catalogSubjects[$0]?.genres ?? [] },
                limit: PersonalDiscovery.maxSeedShelves
            )
        } else if !personalDisplayedSeedIDs.isEmpty {
            let byID = Dictionary(uniqueKeysWithValues: profile.seeds.map { ($0.subjectID, $0) })
            let restored = personalDisplayedSeedIDs.compactMap { byID[$0] }
            displaySeeds = restored.isEmpty
                ? Array(profile.seeds.prefix(PersonalDiscovery.maxSeedShelves))
                : restored
        } else {
            displaySeeds = Array(profile.seeds.prefix(PersonalDiscovery.maxSeedShelves))
        }
        let rowSalt = "\(day)#\(personalRowSalt)"
        let fingerprint = "v2;" + profile.key + ";" + day + ";" + displaySeeds.map(\.subjectID).joined(separator: ",") + ";s\(personalRowSalt)"
        let regionTagLists = accountSubjectTags.values.map { $0.map(\.name) } + Array(accountCollectionTags.values)
        let preferredRegions = PersonalDiscovery.preferredRegions(from: regionTagLists)
        if profile.isEmpty {
            let weekday = DiscoveryPolicy.calendar.component(.weekday, from: .now)
            let todayIDs = catalogDays[weekday] ?? []
            let followed = Set(personalRows(matching: [1, 3, 4], states: [.planned, .watching, .paused]).map(\.0))
            let todayOnly = PersonalDiscovery.todayForYouShelf(todayIDs: todayIDs, followed: followed, at: .now)
            applyPersonalDiscoveryShelves(todayOnly.map { [$0] } ?? [])
            personalDiscoveryFingerprint = fingerprint
            personalSeedNeedsRotate = false
            persistDiscovery(); persistCatalog()
            return
        }
        if !force,
           fingerprint == personalDiscoveryFingerprint,
           !existingPersonal.isEmpty,
           existingPersonal.allSatisfy({ $0.day == day }) {
            personalSeedNeedsRotate = false
            return
        }
        personalDiscoveryGeneration += 1
        let generation = personalDiscoveryGeneration
        let source = catalogReadIdentity
        let client = catalogClient
        let seedIDs = profile.seeds.map(\.subjectID)
        let exclusion = personalDiscoveryExclusion(seedIDs: seedIDs)
        let excludeBgm = Set(exclusion.hard.compactMap { id -> Int? in
            guard id.hasPrefix("bgm-"), let value = Int(id.dropFirst(4)) else { return nil }
            return value
        })
        let ownedSeries = personalOwnedSeriesKeys()

        var orderedCandidates = displaySeeds
        var seenCandidateIDs = Set(displaySeeds.map(\.subjectID))
        for seed in profile.seeds where seenCandidateIDs.insert(seed.subjectID).inserted {
            orderedCandidates.append(seed)
            if orderedCandidates.count >= PersonalDiscovery.fetchSeedLimit { break }
        }
        let primarySeeds = Array(orderedCandidates.prefix(PersonalDiscovery.maxSeedShelves))
        let backupSeeds = Array(orderedCandidates.dropFirst(primarySeeds.count))

        async let primarySeedTask: [(InterestProfile.Seed, [PersonalDiscoveryHit])] = withTaskGroup(
            of: (Int, InterestProfile.Seed, [PersonalDiscoveryHit]).self
        ) { group in
            for (idx, seed) in primarySeeds.enumerated() {
                group.addTask {
                    let hits = await self.personalHitsForSeed(seed, profile: profile, excludeBgm: excludeBgm, client: client)
                    return (idx, seed, hits)
                }
            }
            var entries: [(Int, InterestProfile.Seed, [PersonalDiscoveryHit])] = []
            for await item in group { entries.append(item) }
            return entries.sorted { $0.0 < $1.0 }.map { ($0.1, $0.2) }
        }
        async let bingeTask = personalBingeHits(
            profile: profile,
            excluding: excludeBgm,
            client: client
        )
        let changeTags = profile.changeTasteTags
        async let changeTask = personalTagHits(
            tags: changeTags,
            seedLabel: "changeTaste",
            excluding: excludeBgm,
            client: client,
            profile: profile,
            minimumScore: 7.2,
            sort: "rank"
        )
        async let seasonTask = personalSeasonHits(
            profile: profile, excluding: excludeBgm,
            preferredRegions: preferredRegions, client: client
        )

        var seedPairs = await primarySeedTask
        let bingeHits = await bingeTask
        let changeHits = await changeTask
        let seasonResult = await seasonTask
        guard !Task.isCancelled, generation == personalDiscoveryGeneration, source == catalogReadIdentity else { return }

        var seedSeenIDs = Set<String>()
        var seedSeenSeries = Set<String>()
        var seenIDs = Set<String>()
        var seenSeries = Set<String>()
        var built: [DiscoveryShelf] = []
        var peeks: [DiscoveryKind: String] = [:]
        var actualSeedIDs: [String] = []

        func recordHomepageExposure(of shelf: DiscoveryShelf, from hits: [PersonalDiscoveryHit]) {
            for pick in shelf.picks.prefix(PersonalDiscovery.homepageLimit) {
                seenIDs.insert(pick.subjectID)
                let name = hits.first(where: { "bgm-\($0.subject.id)" == pick.subjectID })
                    .map { $0.subject.name_cn?.isEmpty == false ? $0.subject.name_cn! : $0.subject.name }
                    ?? pick.subjectID
                let key = PersonalDiscovery.seriesKey(name)
                if !key.isEmpty { seenSeries.insert(key) }
            }
        }

        let seedKinds: [DiscoveryKind] = [.seedForYou, .seedForYouB]
        var backupCursor = 0
        var seedIndex = 0
        while built.filter({ $0.kind == .seedForYou || $0.kind == .seedForYouB }).count < seedKinds.count {
            let candidatePair: (InterestProfile.Seed, [PersonalDiscoveryHit])
            if seedIndex < seedPairs.count {
                candidatePair = seedPairs[seedIndex]
                seedIndex += 1
            } else if backupCursor < backupSeeds.count {
                let nextSeed = backupSeeds[backupCursor]
                backupCursor += 1
                let hits = await personalHitsForSeed(nextSeed, profile: profile, excludeBgm: excludeBgm, client: client)
                guard !Task.isCancelled, generation == personalDiscoveryGeneration, source == catalogReadIdentity else { return }
                seedPairs.append((nextSeed, hits))
                candidatePair = (nextSeed, hits)
            } else {
                break
            }
            let (seed, seedOnly) = candidatePair
            for hit in seedOnly { mergeCatalog(hit.subject) }
            let recs = seedOnly.filter { !$0.fromTagFill }
            let similar = seedOnly.filter(\.fromTagFill)
            let evidence = PersonalDiscovery.seedEvidence(seed: seed, recCount: recs.count, usedTagFill: !similar.isEmpty)
            let kind = seedKinds[built.filter({ $0.kind == .seedForYou || $0.kind == .seedForYouB }).count]
            if let shelf = PersonalDiscovery.takeShelf(
                kind: kind,
                title: evidence.title(seedTitle: seed.title),
                hits: seedOnly,
                padHits: [],
                excluding: exclusion.hard,
                seenIDs: &seedSeenIDs,
                seenSeries: &seedSeenSeries,
                ownedSeries: ownedSeries,
                preferredRegions: preferredRegions,
                salt: rowSalt + ":seed:\(seed.subjectID)",
                limit: PersonalDiscovery.detailPoolLimit,
                minimum: PersonalDiscovery.minimumPicks
            ) {
                if shelf.picks.count > PersonalDiscovery.homepageLimit {
                    peeks[kind] = shelf.picks[PersonalDiscovery.homepageLimit].subjectID
                }
                recordHomepageExposure(of: shelf, from: seedOnly)
                built.append(shelf)
                actualSeedIDs.append(seed.subjectID)
                if rotate { history.insert(seed.subjectID) }
            }
        }

        for hit in bingeHits + changeHits + seasonResult.hits {
            mergeCatalog(hit.subject)
        }

        if let shelf = PersonalDiscovery.takeShelf(
            kind: .forYouHighRated,
            title: DiscoveryKind.forYouHighRated.title,
            hits: bingeHits,
            padHits: [],
            excluding: exclusion.hard,
            seenIDs: &seenIDs,
            seenSeries: &seenSeries,
            ownedSeries: ownedSeries,
            reasonTag: profile.likedTags.first?.name,
            preferredRegions: preferredRegions,
            salt: rowSalt + ":high",
            scoreExtra: { subject in
                let taste = profile.tasteMatchScore(
                    tags: subject.tags ?? [],
                    fallbackTags: subject.meta_tags ?? []
                )
                return max(0.01, taste * PersonalDiscovery.bingeLengthWeight(subject))
            },
            limit: PersonalDiscovery.detailPoolLimit,
            minimum: PersonalDiscovery.minimumPicks
        ) {
            if shelf.picks.count > PersonalDiscovery.homepageLimit {
                peeks[.forYouHighRated] = shelf.picks[PersonalDiscovery.homepageLimit].subjectID
            }
            built.append(shelf)
        }

        if !seasonResult.hits.isEmpty,
           let shelf = PersonalDiscovery.takeShelf(
            kind: .seasonTaste,
            title: seasonResult.title,
            hits: seasonResult.hits,
            padHits: [],
            excluding: exclusion.hard,
            seenIDs: &seenIDs,
            seenSeries: &seenSeries,
            ownedSeries: ownedSeries,
            preferredRegions: preferredRegions,
            salt: rowSalt + ":season",
            scoreExtra: { subject in
                let taste = profile.tasteMatchScore(
                    tags: subject.tags ?? [],
                    fallbackTags: subject.meta_tags ?? []
                )
                return max(0.01, taste) * PersonalDiscovery.dropWeight(subject)
            },
            limit: PersonalDiscovery.detailPoolLimit,
            minimum: PersonalDiscovery.minimumPicks
           ) {
            if shelf.picks.count > PersonalDiscovery.homepageLimit {
                peeks[.seasonTaste] = shelf.picks[PersonalDiscovery.homepageLimit].subjectID
            }
            built.append(shelf)
        }

        if !changeTags.isEmpty,
           let shelf = PersonalDiscovery.takeShelf(
            kind: .changeTaste,
            hits: changeHits,
            padHits: [],
            excluding: exclusion.hard,
            seenIDs: &seenIDs,
            seenSeries: &seenSeries,
            ownedSeries: ownedSeries,
            reasonTag: changeTags.first,
            preferredRegions: preferredRegions,
            salt: rowSalt + ":change",
            limit: PersonalDiscovery.detailPoolLimit,
            minimum: PersonalDiscovery.minimumPicks
           ) {
            if shelf.picks.count > PersonalDiscovery.homepageLimit {
                peeks[.changeTaste] = shelf.picks[PersonalDiscovery.homepageLimit].subjectID
            }
            built.append(shelf)
        }

        let weekday = DiscoveryPolicy.calendar.component(.weekday, from: .now)
        let todayIDs = catalogDays[weekday] ?? []
        let followed = Set(personalRows(matching: [1, 3, 4], states: [.planned, .watching, .paused]).map(\.0))
        if let shelf = PersonalDiscovery.todayForYouShelf(todayIDs: todayIDs, followed: followed) {
            built.append(shelf)
        }

        if built.isEmpty, !existingPersonal.isEmpty, !force {
            personalDiscoveryFingerprint = fingerprint
            personalSeedNeedsRotate = false
            return
        }
        // Keep existing cached personal shelves when a manual/offline refresh yields nothing (#31).
        if built.isEmpty, !existingPersonal.isEmpty {
            personalSeedNeedsRotate = false
            return
        }
        if rotate { personalSeedHistory = history }
        personalDisplayedSeedIDs = actualSeedIDs.isEmpty ? primarySeeds.map(\.subjectID) : actualSeedIDs
        personalSeedNeedsRotate = false
        personalShelfPeekIDs = peeks
        applyPersonalDiscoveryShelves(built)
        personalDiscoveryFingerprint = fingerprint
        persistDiscovery(); persistCatalog()
    }

    /// Random discovery pick (#27) favoring high-rated unseen works on the homepage.
    func pickRandomDiscoverySubject() -> Subject? {
        let poolIDs = discoveryHomepage.flatMap(\.picks).map(\.subjectID) + catalogPicks + catalogPopular
        var candidates = Array(Set(poolIDs)).compactMap { subject(id: $0) }
            .filter { followOverrides[$0.id] == nil && !accountCollectionIDs.contains($0.id) }
        if candidates.isEmpty {
            candidates = Array(Set(poolIDs)).compactMap { subject(id: $0) }
        }
        if candidates.isEmpty, usesFixtures {
            candidates = library.subjects
        }
        return candidates.randomElement()
    }
    func publishDiscovery(_ shelves: [DiscoveryShelf]) {
        if discoverBrowsingShelf || !discoverPath.isEmpty {
            pendingDiscoveryShelves = shelves
        } else {
            discoveryShelves = shelves
            pendingDiscoveryShelves = nil
        }
    }
    func applyPendingDiscovery() {
        guard !discoverBrowsingShelf, discoverPath.isEmpty else { return }
        if let pending = pendingDiscoveryShelves { discoveryShelves = pending; pendingDiscoveryShelves = nil }
        if let popular = pendingPopular { catalogPopular = popular; pendingPopular = nil }
    }
    func makeDiscoveryTodayShelf() -> DiscoveryShelf? {
        let day = DiscoveryPolicy.day(.now)
        let weekday = DiscoveryPolicy.calendar.component(.weekday, from: .now)
        let picks = (catalogDays[weekday] ?? []).compactMap { catalogSubjects[$0] }.map {
            DiscoveryPick(subjectID: $0.id, reason: "今日有放送安排 · 不代表资源已更新", family: $0.bgmSubjectId)
        }
        guard !picks.isEmpty else { return nil }
        return DiscoveryShelf(kind: .today, title: "今日放送", day: day, picks: picks)
    }
    func updateDiscoveryToday() {
        // Keep the explicit 16-item UI fixture intact. Replacing only its
        // "today" row with the small base demo calendar invalidates the tour.
        guard !hasDiscoveryFixtures else { return }
        let weekday = DiscoveryPolicy.calendar.component(.weekday, from: .now)
        let todayIDs = catalogDays[weekday] ?? []
        let followed = Set(personalRows(matching: [1, 3, 4], states: [.planned, .watching, .paused]).map(\.0))
        func updated(_ shelves: [DiscoveryShelf]) -> [DiscoveryShelf] {
            var next = shelves.filter { $0.kind != .today && $0.kind != .todayForYou }
            if let today = makeDiscoveryTodayShelf() { next.append(today) }
            if let personal = PersonalDiscovery.todayForYouShelf(todayIDs: todayIDs, followed: followed) {
                next.append(personal)
            }
            return next
        }
        if let pending = pendingDiscoveryShelves { pendingDiscoveryShelves = updated(pending) }
        discoveryShelves = updated(discoveryShelves)
    }
    func preheatDiscoveryNearFocus(_ focus: String?) async {
        guard let focus, let pick = discoveryPick(for: focus) else { return }
        let picks = discoveryHomepage.flatMap(\.picks)
        guard let index = picks.firstIndex(where: { $0.id == pick.id }) else { return }
        let nearby = picks[max(0, index - 1)...min(picks.count - 1, index + 1)]
        await withTaskGroup(of: Void.self) { group in
            for entry in nearby {
                group.addTask { await self.preheatDiscoverySubject(entry.id) }
            }
        }
    }
    private func preheatDiscoverySubject(_ id: String) async {
        guard catalogSubjects[id]?.isRealCatalog == true else { return }
        await loadArtwork(id, preheatLogo: false)
        guard !Task.isCancelled, let subject = catalogSubjects[id] else { return }
        if let backdrop = subject.backdropURL { try? await environment.artworkCache.prefetch(backdrop) }
        guard !Task.isCancelled else { return }
        if let logo = subject.titleLogoURL { try? await environment.artworkCache.prefetchTitleLogo(logo) }
    }
    func discoveryPick(for focus: String) -> DiscoveryPick? {
        for shelf in discoveryShelves {
            if let pick = shelf.picks.first(where: { discoveryFocusID(shelf.kind, $0.subjectID) == focus }) { return pick }
        }
        return nil
    }
    func discoveryFocusID(_ kind: DiscoveryKind, _ id: String) -> String {
        "\(kind == .season ? "season" : "discovery-" + kind.rawValue)-\(id)"
    }
    func installDiscoveryFixtures() {
        guard discoveryShelves.isEmpty else { return }
        let date = Date.now
        for (index, kind) in DiscoveryKind.allCases.enumerated() {
            var picks: [DiscoveryPick] = []
            for number in 0..<16 {
                let base = library.subjects[number % library.subjects.count]
                guard let data = try? JSONEncoder().encode(base), var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let id = "discovery-demo-\(kind.rawValue)-\(number)"
                json["id"] = id
                guard let copy = try? JSONSerialization.data(withJSONObject: json), let subject = try? JSONDecoder().decode(Subject.self, from: copy) else { continue }
                catalogSubjects[id] = subject
                let reason: String
                switch kind {
                case .seedForYou: reason = "因为你喜欢《\(base.title)》"
                case .seedForYouB: reason = "看过《\(base.title)》的人还看了"
                case .forYouHighRated: reason = "根据你喜欢的「日常」"
                case .seasonTaste: reason = "本季 · 口味匹配"
                case .changeTaste: reason = "试试「奇幻」"
                case .todayForYou: reason = "今日放送 · 你的追番"
                default: reason = "自造栏目数据 · \(kind.title)"
                }
                picks.append(DiscoveryPick(
                    subjectID: id,
                    reason: reason,
                    prerequisite: number == 1 && kind.isEditorialSearch ? "建议先看：自造前作" : nil,
                    family: index * 100 + number
                ))
            }
            let demo = library.subjects.first?.title ?? "演示"
            let title: String
            switch kind {
            case .seedForYou: title = "因为你喜欢《\(demo)》"
            case .seedForYouB: title = "看过《\(library.subjects.dropFirst().first?.title ?? demo)》的人还看了"
            case .seasonTaste: title = DiscoveryKind.seasonTaste.title
            case .themeA, .themeB: title = DiscoveryPolicy.theme(kind, at: date).title
            default: title = kind.title
            }
            discoveryShelves.append(DiscoveryShelf(kind: kind, title: title, day: DiscoveryPolicy.day(date), picks: picks))
        }
    }
}
