import Foundation
import Observation
import DokiCore

public enum CreditWorksSort: String, CaseIterable, Identifiable, Hashable, Sendable {
    case newest
    case popularity
    case rating

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .newest: return "最新年份"
        case .popularity: return "最多追番"
        case .rating: return "最高评分"
        }
    }
}

public enum CreditWorksViewMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case timeline
    case grid

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .timeline: return "编年史"
        case .grid: return "海报墙"
        }
    }

    public var systemImage: String {
        switch self {
        case .timeline: return "list.bullet.below.rectangle"
        case .grid: return "square.grid.2x2"
        }
    }
}

public struct CreditTimelineEntry: Identifiable, Sendable {
    public let subject: Subject
    public let dateParts: CreditAirDateParts
    public let showYearLabel: Bool
    public let roles: [String]
    public let roleSummary: String?
    public let metadataSummary: String?

    public var id: String { subject.id }

    public init(
        subject: Subject,
        dateParts: CreditAirDateParts,
        showYearLabel: Bool,
        roles: [String],
        roleSummary: String?,
        metadataSummary: String?
    ) {
        self.subject = subject
        self.dateParts = dateParts
        self.showYearLabel = showYearLabel
        self.roles = roles
        self.roleSummary = roleSummary
        self.metadataSummary = metadataSummary
    }
}

public struct CreditTimelineYearGroup: Identifiable, Sendable {
    public let id: String
    public let year: Int?
    public let yearLabel: String
    public let entries: [CreditTimelineEntry]

    public init(id: String, year: Int?, yearLabel: String, entries: [CreditTimelineEntry]) {
        self.id = id
        self.year = year
        self.yearLabel = yearLabel
        self.entries = entries
    }
}

@MainActor @Observable
public final class CreditDetailModel {
    public var detail: CatalogPersonDetail?
    public var works: [Subject] = []
    /// Prioritized Bangumi staff or character-relation labels per subject ID
    /// (e.g. `["导演", "原作", "脚本"]` or `["主角", "主题歌演出"]`).
    public var rolesBySubjectID: [String: [String]] = [:]
    public var actors: [CatalogCredit] = []
    /// Media-aware character cast. Empty when the response has no subject
    /// metadata (older Hub proxy or fixture), in which case `actors` is the
    /// legacy flat fallback.
    public var voiceActors: [CharacterCastEntry] = []
    public var liveActionActors: [CharacterCastEntry] = []
    public var hasCastMetadata = false
    public var loading = false
    public var isEnrichingMetadata = false
    /// Number of older works still waiting for incremental metadata enrichment
    /// (covers, air dates, ratings) beyond the initial page-load batch.
    public private(set) var pendingEnrichmentCount = 0
    /// Monotonic counter incremented whenever an enrichment batch finishes, so
    /// visible un-enriched rows/footers can trigger the next batch.
    public private(set) var enrichmentTick = 0
    public var hasPendingEnrichment: Bool { pendingEnrichmentCount > 0 || isEnrichingMetadata }
    public var error: String?
    public var sortMode: CreditWorksSort = .newest
    public var roleFilter: String? = nil
    public var watchedOnly = false

    private var revision = UUID()
    private var readIdentity: String?
    private var loadedKey: (id: Int, character: Bool, readIdentity: String)?
    private var enrichmentToken: UUID?
    private var enrichmentSource: String?
    private var attemptedEnrichmentIDs = Set<Int>()
    private var enrichmentFailureCounts: [Int: Int] = [:]
    private var enrichmentBackoffUntil: Date?
    @ObservationIgnored private var enrichTask: Task<Void, Never>?
    @ObservationIgnored private var enrichRetryTask: Task<Void, Never>?

    public init() {}

    deinit {
        enrichTask?.cancel()
        enrichRetryTask?.cancel()
    }

    /// Display-ready biography with Bangumi BBCode removed and paragraphs
    /// rejoined so source soft wraps do not fracture the reading column.
    public var summaryParagraphs: [String] {
        BangumiBBCodeCleaner.paragraphs(detail?.summary ?? "")
    }

    public var cleanedSummary: String {
        BangumiBBCodeCleaner.clean(detail?.summary ?? "")
    }

    public var displayFacts: [CatalogPersonDisplayFact] {
        detail?.displayFacts ?? []
    }

    public var localizedCareers: [String] {
        detail?.localizedCareers ?? []
    }

    public var hasActiveFilters: Bool {
        roleFilter != nil || watchedOnly
    }

    public func resetFilters() {
        roleFilter = nil
        watchedOnly = false
    }

    /// Distinct high-level role buckets available across the person's works,
    /// ordered by frequency (tie-broken by role prominence). Empty when fewer
    /// than two distinct buckets exist so filter UI stays signal-rich.
    public var availableRoleFilters: [String] {
        var counts: [String: Int] = [:]
        var bestPriority: [String: Int] = [:]
        for work in works {
            let roles = rolesBySubjectID[work.id] ?? []
            var seenInWork = Set<String>()
            for role in roles {
                let bucket = CreditStaffRoleHelper.filterBucket(for: role)
                if seenInWork.insert(bucket).inserted {
                    counts[bucket, default: 0] += 1
                    let p = CreditStaffRoleHelper.priority(for: role)
                    bestPriority[bucket] = min(bestPriority[bucket] ?? p, p)
                }
            }
        }
        guard counts.count >= 2 else { return [] }
        return counts.keys.sorted { lhs, rhs in
            let lc = counts[lhs, default: 0]
            let rc = counts[rhs, default: 0]
            if lc != rc { return lc > rc }
            let lp = bestPriority[lhs, default: 99]
            let rp = bestPriority[rhs, default: 99]
            if lp != rp { return lp < rp }
            return lhs < rhs
        }
    }

    public func roles(for subjectID: String) -> [String] {
        rolesBySubjectID[subjectID] ?? []
    }

    public func roleSummary(for subjectID: String, limit: Int = 3) -> String? {
        let roles = rolesBySubjectID[subjectID] ?? []
        guard !roles.isEmpty else { return nil }
        return roles.prefix(limit).joined(separator: " · ")
    }

    public func metadataSummary(for subject: Subject) -> String? {
        var parts: [String] = []
        let season = subject.season.trimmingCharacters(in: .whitespacesAndNewlines)
        if !season.isEmpty {
            parts.append(season)
        }
        let genres = subject.genres
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != season }
            .prefix(2)
        if !genres.isEmpty {
            parts.append(genres.joined(separator: " / "))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Compact 1-line subtitle for poster cards & TV shelves: e.g. `"2022 · 导演 / 原作"` or `"2022 · 导演"`.
    public func cardSubtitle(for subject: Subject, followTitle: String? = nil, roleLimit: Int = 2) -> String? {
        let parts = CreditAirDateParts.parse(airDate: subject.airDate, fallbackYear: subject.year)
        let roleText = roles(for: subject.id).prefix(max(1, roleLimit)).joined(separator: " / ")
        var pieces: [String] = []
        if let year = parts.year {
            pieces.append(String(year))
        }
        if !roleText.isEmpty {
            pieces.append(roleText)
        } else if let followTitle, !followTitle.isEmpty {
            pieces.append(followTitle)
        }
        return pieces.isEmpty ? nil : pieces.joined(separator: " · ")
    }

    /// Representative works prioritized for the tilted hero collage backdrop.
    /// Excludes coverless entries whenever titled artwork exists so the hero
    /// never shows blank placeholder tiles.
    public var collageWorks: [Subject] {
        let withArtwork = works.filter { work in
            work.preferredCardPosterURL != nil
                || (work.posterAsset.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false)
        }
        let pool = withArtwork.isEmpty ? works : withArtwork
        let scored = pool.enumerated().map { index, work -> (Subject, Double, Int) in
            let bestRolePriority = (rolesBySubjectID[work.id] ?? []).map { CreditStaffRoleHelper.priority(for: $0) }.min() ?? 12
            let roleBonus = bestRolePriority <= 3 ? 2.5 : (bestRolePriority <= 6 ? 1.2 : 0.0)
            let ratingScore = work.rating ?? 6.8
            let dateBoost = CreditAirDateParts.parse(airDate: work.airDate, fallbackYear: work.year).year.map { $0 >= 2010 ? 0.35 : 0.0 } ?? 0.0
            return (work, ratingScore + roleBonus + dateBoost, index)
        }
        return scored
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                return lhs.2 < rhs.2
            }
            .prefix(12)
            .map(\.0)
    }

    /// Top-rated / core-role masterpieces for Apple TV's dual-shelf layout when a
    /// creator has a large filmography.
    public var featuredMasterpieces: [Subject] {
        let candidates = works.enumerated().sorted { lhs, rhs in
            let lr = lhs.element.rating ?? 0
            let rr = rhs.element.rating ?? 0
            if lr != rr { return lr > rr }
            let lp = (rolesBySubjectID[lhs.element.id] ?? []).map { CreditStaffRoleHelper.priority(for: $0) }.min() ?? 12
            let rp = (rolesBySubjectID[rhs.element.id] ?? []).map { CreditStaffRoleHelper.priority(for: $0) }.min() ?? 12
            if lp != rp { return lp < rp }
            let ld = CreditAirDateParts.parse(airDate: lhs.element.airDate, fallbackYear: lhs.element.year).sortKey
            let rd = CreditAirDateParts.parse(airDate: rhs.element.airDate, fallbackYear: rhs.element.year).sortKey
            if ld != rd { return ld > rd }
            return lhs.offset < rhs.offset
        }
        return Array(candidates.prefix(8).map(\.element))
    }

    public func watchedCount(model: AppModel) -> Int {
        works.filter { isWatchedOrWatching($0, model: model) }.count
    }

    public func isWatchedOrWatching(_ subject: Subject, model: AppModel) -> Bool {
        let tracked = model.followOverrides[subject.id] != nil
            || model.accountCollectionIDs.contains(subject.id)
            || model.usesFixtures
        guard tracked else { return false }
        let state = model.resolvedFollowState(for: subject.id)
        return state == .completed || state == .watching
    }

    public func filteredWorks(model: AppModel) -> [Subject] {
        let base = works.filter { work in
            if let roleFilter {
                let buckets = (rolesBySubjectID[work.id] ?? []).map { CreditStaffRoleHelper.filterBucket(for: $0) }
                if !buckets.contains(roleFilter) { return false }
            }
            if watchedOnly && !isWatchedOrWatching(work, model: model) {
                return false
            }
            return true
        }
        return sortedWorks(base, mode: sortMode)
    }

    /// Total Bangumi audience/follower count (`collected + watching + wish`, fallback `ratingCount`).
    public nonisolated static func audienceCount(for subject: Subject) -> Int {
        guard let stats = subject.statistics else { return 0 }
        let collectionSum = max(0, stats.collected ?? 0)
            + max(0, stats.watching ?? 0)
            + max(0, stats.wish ?? 0)
        return max(collectionSum, max(0, stats.ratingCount ?? 0))
    }

    public func sortedWorks(_ list: [Subject], mode: CreditWorksSort) -> [Subject] {
        list.enumerated().sorted { lhs, rhs in
            let ld = CreditAirDateParts.parse(airDate: lhs.element.airDate, fallbackYear: lhs.element.year).sortKey
            let rd = CreditAirDateParts.parse(airDate: rhs.element.airDate, fallbackYear: rhs.element.year).sortKey
            let lr = lhs.element.rating ?? -1
            let rr = rhs.element.rating ?? -1
            let lp = Self.audienceCount(for: lhs.element)
            let rp = Self.audienceCount(for: rhs.element)
            switch mode {
            case .newest:
                if ld != rd { return ld > rd }
                if lr != rr { return lr > rr }
                return lhs.offset < rhs.offset
            case .popularity:
                if lp != rp { return lp > rp }
                if lr != rr { return lr > rr }
                if ld != rd { return ld > rd }
                return lhs.offset < rhs.offset
            case .rating:
                if lr != rr { return lr > rr }
                if lp != rp { return lp > rp }
                if ld != rd { return ld > rd }
                return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    public func timelineEntries(model: AppModel) -> [CreditTimelineEntry] {
        let list = filteredWorks(model: model)
        var lastYearKey: String? = nil
        return list.map { subject in
            let parts = CreditAirDateParts.parse(airDate: subject.airDate, fallbackYear: subject.year)
            let yearKey = parts.year.map(String.init) ?? "unknown"
            let showYear: Bool
            if sortMode == .newest {
                showYear = (yearKey != lastYearKey)
                lastYearKey = yearKey
            } else {
                // When sorted by rating, years aren't monotonic so show every item's year cleanly.
                showYear = true
            }
            return CreditTimelineEntry(
                subject: subject,
                dateParts: parts,
                showYearLabel: showYear,
                roles: roles(for: subject.id),
                roleSummary: roleSummary(for: subject.id),
                metadataSummary: metadataSummary(for: subject)
            )
        }
    }

    public func timelineYearGroups(model: AppModel) -> [CreditTimelineYearGroup] {
        let entries = timelineEntries(model: model)
        guard sortMode == .newest else {
            let groupID = sortMode == .popularity ? "popular" : "rated"
            let label = sortMode == .popularity ? "按追番人数" : "按评分"
            return entries.isEmpty ? [] : [
                CreditTimelineYearGroup(id: groupID, year: nil, yearLabel: label, entries: entries)
            ]
        }
        var groups: [CreditTimelineYearGroup] = []
        var indexByKey: [String: Int] = [:]
        for entry in entries {
            let key = entry.dateParts.year.map(String.init) ?? "unknown"
            if let idx = indexByKey[key] {
                let existing = groups[idx]
                groups[idx] = CreditTimelineYearGroup(
                    id: existing.id,
                    year: existing.year,
                    yearLabel: existing.yearLabel,
                    entries: existing.entries + [entry]
                )
            } else {
                indexByKey[key] = groups.count
                groups.append(
                    CreditTimelineYearGroup(
                        id: key,
                        year: entry.dateParts.year,
                        yearLabel: entry.dateParts.yearLabel,
                        entries: [entry]
                    )
                )
            }
        }
        return groups
    }

    public func load(model: AppModel, id: Int, character: Bool, force: Bool = false) async {
        let source = model.catalogReadIdentity
        if !force,
           let loadedKey,
           loadedKey.id == id,
           loadedKey.character == character,
           loadedKey.readIdentity == source,
           error == nil,
           detail != nil || !works.isEmpty {
            return
        }
        if readIdentity != source || force {
            loadedKey = nil
        }
        enrichTask?.cancel()
        enrichRetryTask?.cancel()
        enrichmentToken = nil
        enrichmentSource = nil
        attemptedEnrichmentIDs.removeAll(keepingCapacity: true)
        enrichmentFailureCounts.removeAll(keepingCapacity: true)
        enrichmentBackoffUntil = nil
        pendingEnrichmentCount = 0
        let token = UUID(); revision = token
        if readIdentity != source {
            detail = nil; works = []; rolesBySubjectID = [:]; actors = []
            voiceActors = []; liveActionActors = []; hasCastMetadata = false
            roleFilter = nil; watchedOnly = false
            readIdentity = source
        }
        loading = true; error = nil
        defer { if revision == token { loading = false } }
        do {
            let client = model.catalogClient
            async let person = client.personDetail(id, character: character, force: force)
            async let related = client.personWorks(id, character: character, force: force)
            async let castTask: [CatalogCharacterCast]? = character ? try await client.characterActors(id, force: force) : nil
            async let voicedTask = Self.fetchPersonCharacters(client: client, id: id, force: force, skip: character)
            let (info, rawWorks, values, voicedCharacters) = try await (person, related, castTask, voicedTask)
            try Task.checkCancellation()
            guard revision == token, model.catalogReadIdentity == source else { return }
            detail = info

            var orderedIDs: [Int] = []
            var workByID: [Int: CatalogPersonWork] = [:]
            var rawRolesByID: [Int: [String]] = [:]
            for work in rawWorks where work.type == 2 && work.id > 0 {
                if workByID[work.id] == nil {
                    orderedIDs.append(work.id)
                    workByID[work.id] = work
                }
                if let staff = work.staff?.trimmingCharacters(in: .whitespacesAndNewlines), !staff.isEmpty {
                    rawRolesByID[work.id, default: []].append(staff)
                }
            }

            // Bangumi `/v0/persons/{id}/subjects` only returns staff credits and
            // omits voice-acting roles, which live on character relations. Merge
            // anime character links so seiyuu pages include the anime they voiced
            // in without duplicating works already returned as staff credits.
            // Do not gate on `info.type`: corporations return [] from this
            // endpoint, while some individual seiyuu records (e.g. 梅田修一朗)
            // carry `type == 2` and would otherwise lose all voiced anime.
            if !character {
                let orderedVoiceRows = voicedCharacters.sorted {
                    ($0.subjectID ?? 0) > ($1.subjectID ?? 0)
                }
                for row in orderedVoiceRows {
                    guard row.subjectType == 2, let subjectID = row.subjectID, subjectID > 0 else { continue }
                    if workByID[subjectID] == nil {
                        orderedIDs.append(subjectID)
                        let cn = row.subjectNameCN?.trimmingCharacters(in: .whitespacesAndNewlines)
                        workByID[subjectID] = CatalogPersonWork(
                            id: subjectID,
                            type: 2,
                            name: row.subjectName ?? "",
                            name_cn: (cn?.isEmpty ?? true) ? nil : cn,
                            image: nil,
                            staff: row.characterRole
                        )
                    }
                    let role = row.characterRole?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    rawRolesByID[subjectID, default: []].append(role.isEmpty ? "配音" : role)
                }
            }

            var resolvedWorks: [Subject] = []
            var nextRoles: [String: [String]] = [:]
            for bgmID in orderedIDs {
                let sid = "bgm-\(bgmID)"
                var subject: Subject
                if let cached = model.subject(id: sid) ?? model.catalogSubjects[sid] {
                    subject = cached
                } else if let raw = workByID[bgmID] {
                    subject = raw.catalogSubject.subject(imageURL: { model.bangumiRoutePolicy.imageURL($0) })
                    model.catalogSubjects[subject.id] = subject
                } else {
                    continue
                }
                subject.followState = model.resolvedFollowState(for: subject.id)
                resolvedWorks.append(subject)
                if let rawRoles = rawRolesByID[bgmID], !rawRoles.isEmpty {
                    nextRoles[sid] = CreditStaffRoleHelper.prioritizedRoles(rawRoles)
                }
            }

            rolesBySubjectID = nextRoles
            works = resolvedWorks

            if let values {
                var unique: [CatalogCredit] = []
                for value in values {
                    let credit = value.credit
                    if let index = unique.firstIndex(where: { $0.id == credit.id }) {
                        unique[index] = unique[index].merging(credit)
                    } else {
                        unique.append(credit)
                    }
                }
                actors = unique
                let breakdown = CharacterCastGrouping.breakdown(from: values)
                voiceActors = breakdown.voiceActors
                liveActionActors = breakdown.liveActionActors
                hasCastMetadata = breakdown.hasSubjectMetadata
            }
            loadedKey = (id, character, source)
            enrichmentToken = token
            enrichmentSource = source

            if !model.usesFixtures {
                prepareBackgroundMetadataEnrichment(model: model, token: token, source: source)
            }
        } catch is CancellationError { }
        catch { if revision == token, model.catalogReadIdentity == source { self.error = "资料暂时无法加载，请重试。" } }
    }

    private nonisolated static func fetchPersonCharacters(
        client: CatalogClient,
        id: Int,
        force: Bool,
        skip: Bool
    ) async -> [CatalogPersonCharacter] {
        guard !skip, id > 0 else { return [] }
        return (try? await client.personCharacters(id, force: force)) ?? []
    }

    private func missingMetadataSubjectIDs() -> [Int] {
        works.filter { work in
            work.bgmSubjectId > 0
                && !attemptedEnrichmentIDs.contains(work.bgmSubjectId)
                && (work.airDate ?? "").isEmpty
                && work.year == 0
        }
        .map(\.bgmSubjectId)
        .sorted(by: >)
    }

    private func refreshPendingEnrichmentCount() {
        pendingEnrichmentCount = missingMetadataSubjectIDs().count
    }

    /// Loads the next bounded batch of missing subject covers/dates when a
    /// person page scrolls into its older, not-yet-enriched tail. Initial load
    /// handles the first 48 newest works; later scroll-triggered batches keep
    /// each step small and back off on burst failures to respect Bangumi's
    /// anonymous rate limit.
    @discardableResult
    public func enrichNextBatchIfNeeded(model: AppModel, limit: Int = 24) -> Bool {
        guard !loading, !isEnrichingMetadata, error == nil,
              let token = enrichmentToken,
              token == revision,
              let source = enrichmentSource,
              model.catalogReadIdentity == source else { return false }
        if let until = enrichmentBackoffUntil, Date() < until { return false }
        let targetIDs = Array(missingMetadataSubjectIDs().prefix(max(1, limit)))
        guard !targetIDs.isEmpty else {
            pendingEnrichmentCount = 0
            return false
        }
        startBackgroundMetadataEnrichment(model: model, token: token, source: source, targetIDs: targetIDs)
        return true
    }

    /// Enriches works returned by `/v0/persons/{id}/subjects` and character links
    /// (which omit air dates, ratings, genres, and subject covers) with full Bangumi
    /// subject metadata in bounded batches so the chronological timeline displays
    /// real years, months, types, and scores.
    private func prepareBackgroundMetadataEnrichment(model: AppModel, token: UUID, source: String) {
        let missingIDs = missingMetadataSubjectIDs()
        // Cap automatic page-load enrichment at 48 works so prolific voice actors with
        // 200+ credits do not flood Bangumi's public endpoint (~60 req/min anonymous).
        // Higher Bangumi subject IDs generally correspond to newer entries, so enrich
        // those first; scrolling into older rows triggers remaining batches incrementally.
        let targetIDs = Array(missingIDs.prefix(48))
        pendingEnrichmentCount = missingIDs.count
        guard !targetIDs.isEmpty else { return }
        startBackgroundMetadataEnrichment(model: model, token: token, source: source, targetIDs: targetIDs)
    }

    private func startBackgroundMetadataEnrichment(model: AppModel, token: UUID, source: String, targetIDs: [Int]) {
        guard !targetIDs.isEmpty else { return }
        attemptedEnrichmentIDs.formUnion(targetIDs)
        refreshPendingEnrichmentCount()
        let client = model.catalogClient
        isEnrichingMetadata = true
        enrichTask = Task(priority: .utility) { @MainActor [weak self] in
            defer {
                if let self, self.revision == token {
                    self.isEnrichingMetadata = false
                    self.refreshPendingEnrichmentCount()
                    self.enrichmentTick &+= 1
                    self.scheduleEnrichmentRetryIfNeeded(model: model, token: token, source: source)
                }
            }
            let batchSize = 6
            var pendingMerged: [CatalogSubject] = []
            for start in stride(from: 0, to: targetIDs.count, by: batchSize) {
                guard let self, !Task.isCancelled, self.revision == token, model.catalogReadIdentity == source else { return }
                let slice = Array(targetIDs[start..<min(start + batchSize, targetIDs.count)])
                let results = await withTaskGroup(of: (Int, CatalogSubject?).self) { group in
                    for bgmID in slice {
                        group.addTask {
                            let subject = try? await client.subject(bgmID)
                            return (bgmID, subject)
                        }
                    }
                    var list: [(Int, CatalogSubject?)] = []
                    for await item in group {
                        list.append(item)
                    }
                    return list
                }
                guard !Task.isCancelled, self.revision == token, model.catalogReadIdentity == source else { return }
                let succeededIDs = Set(results.compactMap { $0.1 == nil ? nil : $0.0 })
                let failedIDs = results.compactMap { $0.1 == nil ? $0.0 : nil }
                for id in succeededIDs {
                    self.enrichmentFailureCounts[id] = nil
                }
                if !failedIDs.isEmpty {
                    if succeededIDs.isEmpty && slice.count > 1 {
                        // A whole multi-item slice failing indicates network trouble
                        // or HTTP 429; do not burn per-subject retry budget.
                        self.attemptedEnrichmentIDs.subtract(failedIDs)
                    } else {
                        for id in failedIDs {
                            let attempts = (self.enrichmentFailureCounts[id] ?? 0) + 1
                            if attempts >= 2 {
                                // A subject that repeatedly fails on its own (e.g.
                                // deleted upstream) stays attempted so scrolling stops
                                // hammering it.
                                self.enrichmentFailureCounts[id] = nil
                            } else {
                                self.enrichmentFailureCounts[id] = attempts
                                self.attemptedEnrichmentIDs.remove(id)
                            }
                        }
                    }
                }
                let fetched = results.compactMap { $0.1 }.filter { $0.type == 2 && $0.nsfw != true }
                if succeededIDs.isEmpty && slice.count > 1 {
                    // Pause instead of hammering the remaining slices, then resume once.
                    self.enrichmentBackoffUntil = Date().addingTimeInterval(16)
                    if !pendingMerged.isEmpty {
                        model.mergeCatalog(pendingMerged)
                        pendingMerged.removeAll(keepingCapacity: true)
                        self.syncWorksFromCatalog(model: model)
                    }
                    return
                }
                if !fetched.isEmpty {
                    pendingMerged.append(contentsOf: fetched)
                }
                let isFirstFlush = start == 0 && targetIDs.count > 12
                let isBatchMilestone = pendingMerged.count >= 12
                let isLast = start + batchSize >= targetIDs.count
                if !pendingMerged.isEmpty && (isFirstFlush || isBatchMilestone || isLast) {
                    model.mergeCatalog(pendingMerged)
                    pendingMerged.removeAll(keepingCapacity: true)
                    self.syncWorksFromCatalog(model: model)
                }
            }
        }
    }

    private func scheduleEnrichmentRetryIfNeeded(model: AppModel, token: UUID, source: String) {
        guard let until = enrichmentBackoffUntil else { return }
        let delay = max(1, until.timeIntervalSinceNow)
        enrichRetryTask?.cancel()
        enrichRetryTask = Task(priority: .utility) { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.revision == token, model.catalogReadIdentity == source else { return }
            self.enrichmentBackoffUntil = nil
            self.enrichNextBatchIfNeeded(model: model, limit: 24)
        }
    }

    private func syncWorksFromCatalog(model: AppModel) {
        var updated = works
        var changed = false
        for idx in updated.indices {
            let sid = updated[idx].id
            if var enriched = model.catalogSubjects[sid] {
                enriched.followState = model.resolvedFollowState(for: sid)
                if enriched != updated[idx] {
                    updated[idx] = enriched
                    changed = true
                }
            }
        }
        if changed {
            works = updated
        }
        refreshPendingEnrichmentCount()
    }
}
