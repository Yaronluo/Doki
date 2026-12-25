import Foundation
import Observation
import DokiCore

/// Run-scoped model for the 「番剧库」 destination. It owns the condition set,
/// the loaded rows and the paging cursor so navigating into a detail page, the
/// sidebar or another tab keeps the browse state for this app run.
///
/// First-page walls are also snapshotted to disk (see ``CatalogLibrarySession``)
/// so a cold start can paint immediately and soft-revalidate in the background.
@MainActor @Observable
public final class CatalogLibraryModel {
    public typealias Fetch = @Sendable (CatalogLibraryRequest, _ force: Bool) async throws -> CatalogPage
    /// Upper bound on consecutive pages fetched in one batch when client-side
    /// conditions (hide followed) thin the wall below a full row.
    private static let maxAutoPageRequests = 10

    public private(set) var query: CatalogLibraryQuery = .initial
    /// Rows loaded for the current query, before client-side follow filtering.
    /// Stored raw so 「隐藏已追番」 reacts immediately to collection syncs and
    /// local follow changes without refetching or repainting a synthetic list.
    private var loadedSubjects: [Subject] = []
    /// Visible wall rows. When 「隐藏已追番」 is on, this filters ``loadedSubjects``
    /// against the live account collections and local follow overrides.
    public var subjects: [Subject] {
        visibleRows(loadedSubjects)
    }
    private var followedIDs: Set<String> {
        Set(app.followOverrides.keys).union(app.accountCollectionIDs)
    }
    public private(set) var isLoading = false
    public private(set) var isLoadingMore = false
    /// Soft revalidate of page 0 while a wall is already on screen. Never drives
    /// the full-page loading stage.
    public private(set) var isSoftRefreshing = false
    public private(set) var hasMore = true
    /// A first-page failure with no rows on screen. Retry starts a fresh page 0.
    public private(set) var error: String?
    /// A paging failure. The rows already on screen stay and retry repeats the
    /// same offset instead of restarting the list.
    public private(set) var pageError: String?
    /// Soft-refresh failure while rows remain. The wall stays; the footer can
    /// explain that the directory could not be updated.
    public private(set) var refreshNotice: String?
    /// A visible explanation when the page adjusted the requested conditions or
    /// when the upstream window ended the list.
    public private(set) var notice: String?
    public private(set) var endReason: CatalogLibraryEndReason?
    public private(set) var didLoad = false
    /// The reader explicitly cancelled the first page. Shown as its own end
    /// state with a reload action instead of an endless spinner or a fabricated
    /// network failure.
    public private(set) var didCancel = false
    /// Rows the upstream reported for the current scope. Never displayed as an
    /// exact full-directory count: search stops at 1,000 and browse at 9,999.
    public private(set) var reportedTotal: Int?
    @ObservationIgnored public private(set) var lastRequestOffsets: [Int] = []

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private var pager = CatalogLibraryPager(query: .initial)
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var taskToken: UUID?
    @ObservationIgnored private var columns = 6
    @ObservationIgnored private var lastPaintedAt: Date?
    @ObservationIgnored private var snapshotsEnabled: Bool
    @ObservationIgnored private var usesTMDBFallback = false
    @ObservationIgnored private var tmdbFallbackPage = 1
    @ObservationIgnored private var tmdbFallbackTotalPages = 1
    /// Coalesce title/backdrop writes into the first-page snapshot while the
    /// remote moves across the wall.
    @ObservationIgnored private var snapshotArtworkTask: Task<Void, Never>?
    /// Resume arrived while a paused warm still owns the task slot; paint when
    /// that warm finishes instead of leaving a ghost loading stage.
    @ObservationIgnored private var resumeAwaitingWarm = false
    /// DEBUG fixture only: report a real terminal state (search window) after
    /// the first page so the footer state can be inspected deterministically.
    @ObservationIgnored private var forcedEndReason: CatalogLibraryEndReason?

    public init(app: AppModel, fetch: Fetch? = nil, snapshotsEnabled: Bool? = nil) {
        self.app = app
        if let snapshotsEnabled {
            self.snapshotsEnabled = snapshotsEnabled
        } else if ProcessInfo.processInfo.arguments.contains("--demo-catalog-snapshots") {
            // DEBUG/UI: exercise first-page snapshots even under --demo-fixtures.
            self.snapshotsEnabled = true
        } else {
            self.snapshotsEnabled = !app.usesFixtures
        }
        if let fetch {
            self.fetch = fetch
            return
        }
        let client = app.catalogClient
        #if DEBUG
        if app.usesFixtures {
            let mode = Self.fixtureMode()
            let entries = mode == .empty ? [] : Self.fixtureCatalog(app: app)
            let gate = CatalogFixtureGate(mode: mode)
            forcedEndReason = mode == .window ? .searchWindow : nil
            self.fetch = { request, _ in
                try await gate.prepare(offset: request.offset)
                return Self.fixturePage(Self.fixtureEntries(entries, matching: request), request: request)
            }
            return
        }
        #endif
        self.fetch = { request, force in
            switch request {
            case let .search(value): return try await client.librarySearch(value, force: force)
            case let .browse(value): return try await client.browse(value, force: force)
            }
        }
    }

    // MARK: Conditions

    /// Applies a new condition set. The previous wall is dropped so it cannot
    /// appear under the new conditions' name. If that query already has a first
    /// page snapshot, it paints immediately and soft-revalidates; otherwise the
    /// loading stage is shown. In-flight UI writes are invalidated by generation.
    public func apply(_ next: CatalogLibraryQuery) {
        var value = next.normalized
        notice = nil
        refreshNotice = nil
        if !value.isSupported {
            // `.latest` is `/v0/subjects`, which cannot filter by tag, form,
            // rating or vote count. Refusing the combination is better than
            // dropping a condition and presenting a narrower list as the answer.
            value.sort = .heat
            notice = "「最新」排序不支持题材、形式、评分或评分人数筛选，已切换到热度排序。"
        }
        if value == query {
            if error != nil || (subjects.isEmpty && !isLoading && !isSoftRefreshing) { reload() }
            return
        }
        invalidateUIBoundWork(cancelNetwork: true)
        query = value
        pager = CatalogLibraryPager(query: value)
        loadedSubjects = []
        hasMore = true
        endReason = nil
        reportedTotal = nil
        error = nil
        pageError = nil
        isLoading = false
        isLoadingMore = false
        isSoftRefreshing = false
        didLoad = false
        didCancel = false
        lastRequestOffsets = []
        lastPaintedAt = nil
        resumeAwaitingWarm = false
        usesTMDBFallback = false
        tmdbFallbackPage = 1
        tmdbFallbackTotalPages = 1
        if paintFromSnapshotIfPossible() {
            if shouldSoftRevalidate { softRevalidate(force: false) }
        } else {
            start(more: false, soft: false)
        }
    }

    public func clearConditions() {
        apply(.initial)
    }

    /// Called when the destination becomes visible again (tab switch, sidebar).
    /// Existing rows are kept. A first page that was interrupted by leaving the
    /// page is retried, but a reader's explicit cancel stays cancelled until
    /// they ask for the reload. Soft-revalidates when the painted wall is stale.
    public func resume() {
        guard !didCancel else { return }
        if !loadedSubjects.isEmpty {
            if shouldSoftRevalidate { softRevalidate(force: false) }
            return
        }
        if paintFromSnapshotIfPossible() {
            if shouldSoftRevalidate { softRevalidate(force: false) }
            return
        }
        // A detached warm from pause still owns the task slot; mark that resume
        // is waiting so the warm completion can paint instead of ghost-loading.
        guard task == nil else {
            resumeAwaitingWarm = true
            return
        }
        if !didLoad && !isLoading && !isSoftRefreshing && error == nil {
            start(more: false, soft: false)
        }
    }

    /// Stops binding in-flight work to the UI so a response cannot land after
    /// the reader left. The underlying fetch keeps running (and keeps the task
    /// slot) so HTTP cache / first-page snapshots can still be written and a
    /// resume cannot start a parallel load for the same generation hand-off.
    public func pause() {
        guard task != nil || isLoading || isLoadingMore || isSoftRefreshing || resumeAwaitingWarm else { return }
        generation += 1
        resumeAwaitingWarm = false
        isLoading = false
        isLoadingMore = false
        isSoftRefreshing = false
    }

    public func retry() {
        if loadedSubjects.isEmpty { reload() } else if pageError != nil { loadMore() }
        else if refreshNotice != nil { softRevalidate(force: true) }
    }

    /// Stops the first page and reports a real terminal state. Paging is never
    /// cancelled this way: rows already on screen stay browsable. Soft refresh
    /// with a wall cannot be cancelled into an empty cancel stage.
    public func cancelFirstLoad() {
        guard loadedSubjects.isEmpty, task != nil || isLoading || resumeAwaitingWarm else { return }
        resumeAwaitingWarm = false
        invalidateUIBoundWork(cancelNetwork: true)
        isLoading = false
        isLoadingMore = false
        isSoftRefreshing = false
        didLoad = false
        didCancel = true
    }

    /// Restarts the current conditions at page 0. When a wall is already on
    /// screen it is kept until the new first page arrives (force soft refresh).
    /// An empty wall may restore a snapshot first.
    public func reload() {
        didCancel = false
        pageError = nil
        refreshNotice = nil
        error = nil
        lastRequestOffsets = []
        resumeAwaitingWarm = false
        if task != nil {
            // Abandon any in-flight UI/warm slot so an explicit reload cannot
            // stall behind a cancelled park (fixture gates, paused warms).
            invalidateUIBoundWork(cancelNetwork: true)
        }
        if !loadedSubjects.isEmpty {
            softRevalidate(force: true)
            return
        }
        pager = CatalogLibraryPager(query: query)
        hasMore = true
        endReason = nil
        reportedTotal = nil
        didLoad = false
        lastPaintedAt = nil
        usesTMDBFallback = false
        tmdbFallbackPage = 1
        tmdbFallbackTotalPages = 1
        if paintFromSnapshotIfPossible() {
            softRevalidate(force: true)
            return
        }
        // Empty hard reload bypasses HTTP SWR so "重新加载" is not a stale hit.
        start(more: false, soft: false, forceNetwork: true)
    }

    public func loadMore() {
        guard didLoad, error == nil, (refreshNotice == nil || usesTMDBFallback), hasMore,
              !isLoading, !isLoadingMore, !isSoftRefreshing, task == nil else { return }
        start(more: true, soft: false)
    }

    /// Loads the next page when focus or scroll reaches the last two *visible* rows.
    public func nearing(_ id: String) {
        guard let index = subjects.firstIndex(where: { "catalog-\($0.id)" == id || $0.id == id }) else { return }
        let visibleCount = GridRowAlignment.visibleCount(
            totalCount: subjects.count,
            columns: columns,
            hasMore: hasMore
        )
        guard index >= visibleCount - columns * 2 else { return }
        if pageError == nil, refreshNotice == nil { loadMore() }
    }

    public func setColumns(_ count: Int) {
        columns = max(1, count)
    }

    // MARK: Loading

    private var shouldSoftRevalidate: Bool {
        guard !isLoading, !isSoftRefreshing, task == nil else { return false }
        if refreshNotice != nil { return true }
        guard let lastPaintedAt else { return true }
        return Date().timeIntervalSince(lastPaintedAt) >= CatalogLibrarySession.freshLifetime
    }

    private func softRevalidate(force: Bool) {
        if task != nil {
            invalidateUIBoundWork(cancelNetwork: true)
        }
        // Keep the live pager until soft success so a failure cannot reset the
        // paging cursor under an already-loaded multi-page wall.
        endReason = nil
        pageError = nil
        if force { refreshNotice = nil }
        start(more: false, soft: true, forceNetwork: force)
    }

    private func start(more: Bool, soft: Bool, forceNetwork: Bool = false) {
        let current = generation
        let address = app.hubURLString
        let identity = app.catalogReadIdentity
        let token = UUID()
        taskToken = token
        resumeAwaitingWarm = false
        if more {
            isLoadingMore = true
        } else if soft {
            isSoftRefreshing = true
            error = nil
        } else {
            isLoading = true
            error = nil
            pageError = nil
            refreshNotice = nil
        }
        task = Task { [weak self] in
            guard let self else { return }
            await self.perform(
                more: more,
                soft: soft,
                forceNetwork: forceNetwork,
                generation: current,
                address: address,
                identity: identity
            )
            if self.taskToken == token {
                self.task = nil
                self.taskToken = nil
                self.finishDetachedWarmIfNeeded()
            }
        }
    }

    /// After a paused warm finishes, paint the snapshot if resume already asked
    /// for the wall; otherwise leave the empty UI untouched until resume.
    private func finishDetachedWarmIfNeeded() {
        guard resumeAwaitingWarm else { return }
        resumeAwaitingWarm = false
        guard !didCancel, loadedSubjects.isEmpty else { return }
        if paintFromSnapshotIfPossible() {
            if shouldSoftRevalidate { softRevalidate(force: false) }
            return
        }
        if error == nil, !isLoading, !isSoftRefreshing {
            start(more: false, soft: false)
        }
    }

    private func perform(
        more: Bool,
        soft: Bool,
        forceNetwork: Bool,
        generation current: Int,
        address: String,
        identity: String
    ) async {
        defer {
            if generation == current {
                isLoading = false
                isLoadingMore = false
                isSoftRefreshing = false
            }
        }
        let rowWidth = max(1, columns)
        let initialFullRows = (soft && !more) ? 0 : (subjects.count / rowWidth)
        var added: [Subject] = []
        var requests = 0
        // Soft refresh uses a temporary pager so failure cannot rewind the live cursor.
        var softPager: CatalogLibraryPager? = (soft && !more) ? CatalogLibraryPager(query: query) : nil
        if !app.usesFixtures, (usesTMDBFallback && more) || (!forceNetwork && app.bangumiRoutePolicy.circuitSnapshot.isDegraded) {
            if await performTMDBFallback(
                more: more,
                soft: soft,
                generation: current,
                address: address,
                identity: identity
            ) {
                return
            }
        }
        do {
            repeat {
                requests += 1
                let request: CatalogLibraryRequest?
                if let temporary = softPager {
                    request = temporary.next
                } else {
                    request = pager.next
                }
                guard (softPager?.hasMore ?? hasMore) || soft, let request else { break }
                if generation == current {
                    lastRequestOffsets.append(request.offset)
                }
                let page = try await fetch(request, forceNetwork)
                // Decide UI ownership before touching the pager: a cancelled or
                // paused generation must not consume the cursor a newer load
                // already owns (cancel→retry and apply races).
                let expectedQuery = softPager?.query ?? pager.query
                let uiLive = generation == current
                    && address == app.hubURLString
                    && identity == app.catalogReadIdentity
                    && query == expectedQuery
                if !uiLive {
                    if !more {
                        let warm = page.data.filter { query.matchesClientFilters($0) }
                        let snapshotRows = warm.compactMap { subject(for: $0, merge: false) }
                        persistFirstPage(
                            snapshotRows,
                            reportedTotal: page.total,
                            identity: identity,
                            query: query
                        )
                    }
                    return
                }
                let entries: [CatalogSubject]
                if var temporary = softPager {
                    entries = try temporary.consume(page)
                    softPager = temporary
                    if soft, !more {
                        pager = temporary
                    }
                } else {
                    entries = try pager.consume(page)
                }
                let mapped = entries.compactMap { subject(for: $0, merge: true) }
                if !more {
                    persistFirstPage(
                        visibleRows(mapped),
                        reportedTotal: (softPager ?? pager).reportedTotal ?? page.total,
                        identity: identity,
                        query: query
                    )
                }
                if soft, !more {
                    replaceFirstPage(mapped)
                } else {
                    append(mapped)
                }
                added += mapped
                hasMore = pager.hasMore
                endReason = pager.endReason
                reportedTotal = pager.reportedTotal
                if let forcedEndReason {
                    hasMore = false
                    endReason = forcedEndReason
                }
                didLoad = true
                lastPaintedAt = .now
                refreshNotice = nil
                error = nil
                pageError = nil
            } while (added.isEmpty || (subjects.count / rowWidth) <= initialFullRows)
                && hasMore && requests < Self.maxAutoPageRequests && !soft
            guard generation == current else { return }
            error = nil
            if !soft { pageError = nil }
            refreshNotice = nil
        } catch is CancellationError {
        } catch {
            app.syncBangumiCircuitState()
            guard generation == current, !Task.isCancelled else { return }
            if !app.usesFixtures,
               await performTMDBFallback(
                   more: more,
                   soft: soft,
                   generation: current,
                   address: address,
                   identity: identity
               ) {
                return
            }
            if soft, !subjects.isEmpty {
                refreshNotice = "目录未能更新，已保留当前内容。"
            } else if subjects.isEmpty {
                self.error = "暂时无法读取番剧目录，请检查网络后重试。"
            } else {
                self.pageError = "这一页没有载入成功，已保留当前内容。"
            }
        }
    }

    private func performTMDBFallback(
        more: Bool,
        soft: Bool,
        generation current: Int,
        address: String,
        identity: String
    ) async -> Bool {
        guard let tmdb = app.directTMDB else { return false }
        let targetPage = more ? (tmdbFallbackPage + 1) : 1
        if more, targetPage > tmdbFallbackTotalPages { return false }
        let activeQuery = query
        do {
            let discovered = try await tmdb.discoverAnime(
                query: activeQuery,
                page: targetPage,
                language: app.tmdbLanguage
            )
            try Task.checkCancellation()
            guard generation == current,
                  address == app.hubURLString,
                  identity == app.catalogReadIdentity,
                  query == activeQuery else { return false }
            var mapped: [Subject] = []
            mapped.reserveCapacity(discovered.hits.count)
            for hit in discovered.hits {
                let subject = await app.subjectFromTMDBHitOrUnmapped(hit)
                mapped.append(subject)
            }
            guard !Task.isCancelled,
                  generation == current,
                  address == app.hubURLString,
                  identity == app.catalogReadIdentity,
                  query == activeQuery else { return false }
            guard !mapped.isEmpty else { return false }
            usesTMDBFallback = true
            tmdbFallbackPage = discovered.page
            tmdbFallbackTotalPages = discovered.totalPages
            if more {
                append(mapped)
            } else {
                loadedSubjects = mapped
            }
            hasMore = discovered.hasMore
            endReason = hasMore ? nil : .exhausted
            reportedTotal = discovered.totalResults
            didLoad = true
            lastPaintedAt = .now
            error = nil
            pageError = nil
            refreshNotice = "Bangumi 暂不可达 · 当前由 TMDB 提供动漫片库"
            return true
        } catch {
            return false
        }
    }

    private func invalidateUIBoundWork(cancelNetwork: Bool) {
        generation += 1
        resumeAwaitingWarm = false
        snapshotArtworkTask?.cancel()
        snapshotArtworkTask = nil
        if cancelNetwork {
            task?.cancel()
        }
        task = nil
        taskToken = nil
    }

    private func replaceFirstPage(_ first: [Subject]) {
        // Soft refresh replaces the opening screen and drops any previously
        // appended pages so new/old IDs cannot interleave. Pager already ate
        // page 0; hasMore follows the fresh cursor.
        loadedSubjects = first
        hasMore = pager.hasMore
        if let forcedEndReason {
            hasMore = false
            endReason = forcedEndReason
        }
    }

    private func append(_ values: [Subject]) {
        guard !values.isEmpty else { return }
        var seen = Set(loadedSubjects.map(\.id))
        loadedSubjects += values.filter { seen.insert($0.id).inserted }
    }

    /// Client-side follow condition over the raw loaded rows. Reading
    /// `app.followOverrides` / `app.accountCollectionIDs` here keeps the wall
    /// reactive when account sync or a local follow action changes them.
    private func visibleRows(_ rows: [Subject]) -> [Subject] {
        guard query.excludeFollowed else { return rows }
        let followed = followedIDs
        return rows.filter { !followed.contains($0.id) }
    }

    @discardableResult
    private func paintFromSnapshotIfPossible() -> Bool {
        guard snapshotsEnabled else { return false }
        guard let entry = CatalogLibrarySession.entry(
            from: app.contentStore,
            identity: app.catalogReadIdentity,
            query: query
        ) else { return false }
        let mapped = Array(entry.subjects.prefix(CatalogLibrarySession.maxSubjects)).map { item in
            guard !app.usesFixtures, item.isRealCatalog else { return item }
            var copy = item
            copy.followState = app.resolvedFollowState(for: item.id)
            return copy
        }
        guard !visibleRows(mapped).isEmpty else { return false }
        loadedSubjects = mapped
        for subject in loadedSubjects {
            if var existing = app.catalogSubjects[subject.id] {
                // Snapshot artwork must enrich a live row that arrived without logos.
                if existing.titleLogoURL == nil { existing.titleLogoURL = subject.titleLogoURL }
                if existing.titleLogoAspect == nil { existing.titleLogoAspect = subject.titleLogoAspect }
                if existing.backdropURL == nil { existing.backdropURL = subject.backdropURL }
                app.catalogSubjects[subject.id] = existing
            } else {
                app.catalogSubjects[subject.id] = subject
            }
        }
        reportedTotal = entry.reportedTotal
        didLoad = true
        didCancel = false
        error = nil
        pageError = nil
        refreshNotice = nil
        hasMore = true
        endReason = nil
        lastPaintedAt = entry.savedAt
        pager = CatalogLibraryPager(query: query)
        return true
    }

    private func persistFirstPage(_ subjects: [Subject], reportedTotal: Int?, identity: String, query: CatalogLibraryQuery) {
        guard snapshotsEnabled, !subjects.isEmpty, identity == app.catalogReadIdentity else { return }
        let enriched = subjects.map { row -> Subject in
            var copy = row
            if let live = app.catalogSubjects[row.id] {
                copy.titleLogoURL = live.titleLogoURL ?? copy.titleLogoURL
                copy.titleLogoAspect = live.titleLogoAspect ?? copy.titleLogoAspect
                copy.backdropURL = live.backdropURL ?? copy.backdropURL
            }
            if !app.usesFixtures, copy.isRealCatalog {
                copy.followState = .planned
            }
            return copy
        }
        let entry = CatalogLibrarySnapshotEntry(
            query: query,
            subjects: enriched,
            reportedTotal: reportedTotal,
            savedAt: .now
        )
        CatalogLibrarySession.upsert(entry, identity: identity, into: app.contentStore, synchronous: false)
    }

    /// Mirror a resolved title logo / backdrop onto the visible wall row and
    /// debounce a first-page snapshot rewrite so the next cold start already
    /// has the logo URL.
    public func absorbArtwork(_ id: String) {
        guard let live = app.catalogSubjects[id],
              let index = loadedSubjects.firstIndex(where: { $0.id == id }) else { return }
        loadedSubjects[index].titleLogoURL = live.titleLogoURL
        loadedSubjects[index].titleLogoAspect = live.titleLogoAspect
        if let backdrop = live.backdropURL { loadedSubjects[index].backdropURL = backdrop }
        guard snapshotsEnabled, index < CatalogLibrarySession.maxSubjects else { return }
        snapshotArtworkTask?.cancel()
        let identity = app.catalogReadIdentity
        let capturedQuery = query
        let capturedGeneration = generation
        let total = reportedTotal
        snapshotArtworkTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            guard generation == capturedGeneration,
                  query == capturedQuery,
                  identity == app.catalogReadIdentity else { return }
            persistFirstPage(
                Array(visibleRows(loadedSubjects).prefix(CatalogLibrarySession.maxSubjects)),
                reportedTotal: total,
                identity: identity,
                query: capturedQuery
            )
        }
    }

    public func syncAccountFollowStates() {
        guard !app.usesFixtures else { return }
        for index in loadedSubjects.indices where loadedSubjects[index].isRealCatalog {
            loadedSubjects[index].followState = app.resolvedFollowState(for: loadedSubjects[index].id)
        }
    }

    private func subject(for entry: CatalogSubject, merge: Bool) -> Subject? {
        #if DEBUG
        if app.usesFixtures {
            return fixtureSubject(entry)
        }
        #endif
        if merge {
            app.mergeCatalog(entry)
            return app.catalogSubjects["bgm-\(entry.id)"]
        }
        // Detached warm / snapshot only: never mutate the live catalog map.
        let policy = app.bangumiRoutePolicy
        var value = entry.subject(
            weekday: app.catalogSubjects["bgm-\(entry.id)"]?.weekday ?? 0,
            fallback: app.catalogSubjects["bgm-\(entry.id)"],
            imageURL: { policy.imageURL($0) }
        )
        value.followState = app.resolvedFollowState(for: value.id)
        return value
    }

    // MARK: Fixtures (DEBUG)

    #if DEBUG
    /// Deterministic offline catalogue used by `--demo-fixtures`. It exercises
    /// the same pager, so paging/retry states are real model states.
    private static func fixtureCatalog(app: AppModel) -> [CatalogSubject] {
        let templates = app.library.subjects
        guard !templates.isEmpty else { return [] }
        var entries: [CatalogSubject] = []
        for index in 0..<60 {
            let template = templates[index % templates.count]
            let form = CatalogLibraryForm.allCases[index % CatalogLibraryForm.allCases.count]
            let year = 2026 - (index / 12)
            let month = (index % 12) + 1
            let json: [String: Any] = [
                "id": 700_000 + index,
                "type": 2,
                "name": template.title,
                "name_cn": template.title,
                "date": String(format: "%04d-%02d-01", year, month),
                "platform": form == .ona ? "WEB" : form.title,
                "eps": 12,
                "rating": [
                    "score": 7.0 + Double(index % 20) / 10,
                    "rank": index + 1,
                    "total": 150 + (index % 15) * 100
                ],
                "tags": [["name": "日常"], ["name": "科幻"]]
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: json),
                  let entry = try? JSONDecoder().decode(CatalogSubject.self, from: data) else { continue }
            entries.append(entry)
        }
        return entries
    }

    /// Applies the request's conditions to the fixture rows so a screenshot or a
    /// UI assertion never shows rows that contradict the applied conditions.
    nonisolated private static func fixtureEntries(_ entries: [CatalogSubject],
                                                  matching request: CatalogLibraryRequest) -> [CatalogSubject] {
        switch request {
        case let .search(value):
            let airDate = value.body.filter.air_date ?? []
            let forms = value.body.filter.meta_tags ?? []
            let tags = value.body.filter.tag ?? []
            let minRating = value.body.filter.rating?.compactMap { filter -> Double? in
                guard filter.hasPrefix(">=") else { return nil }
                return Double(filter.dropFirst(2))
            }.max()
            let minVotes = value.body.filter.rating_count?.compactMap { filter -> Int? in
                guard filter.hasPrefix(">=") else { return nil }
                return Int(filter.dropFirst(2))
            }.max()
            return entries.filter { entry in
                let date = entry.date ?? ""
                if airDate.count == 2 {
                    let lower = String(airDate[0].drop { $0 == ">" || $0 == "=" })
                    let upper = String(airDate[1].drop { $0 == "<" || $0 == "=" })
                    guard date >= lower, date < upper else { return false }
                }
                if !forms.isEmpty, !forms.contains(entry.platform ?? "") { return false }
                if !tags.isEmpty, !tags.allSatisfy({ tag in (entry.tags ?? []).contains { $0.name == tag } }) { return false }
                if let minRating, (entry.rating?.score ?? 0) < minRating { return false }
                if let minVotes, (entry.rating?.total ?? 0) < minVotes { return false }
                return true
            }
        case let .browse(value):
            guard let year = value.year else { return entries }
            return entries.filter { entry in
                let date = entry.date ?? ""
                guard date.hasPrefix(String(year)) else { return false }
                if let month = value.month {
                    return date.dropFirst(5).prefix(2) == String(format: "%02d", month)
                }
                return true
            }
        }
    }

    nonisolated private static func fixturePage(_ entries: [CatalogSubject], request: CatalogLibraryRequest) -> CatalogPage {
        let offset = min(max(0, request.offset), entries.count)
        let limit = CatalogLibraryPager.pageSize
        let slice = Array(entries.dropFirst(offset).prefix(limit))
        let json: [String: Any] = [
            "total": entries.count,
            "data": slice.map { entry in
                [
                    "id": entry.id, "type": 2, "name": entry.name,
                    "name_cn": entry.name_cn ?? entry.name,
                    "date": entry.date ?? "", "platform": entry.platform ?? "TV",
                    "eps": entry.eps ?? 12,
                    "rating": [
                        "score": entry.rating?.score ?? 0,
                        "rank": entry.rating?.rank ?? 0,
                        "total": entry.rating?.total ?? 0
                    ],
                    "tags": (entry.tags ?? []).map { ["name": $0.name] }
                ]
            }
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: json),
              let page = try? JSONDecoder().decode(CatalogPage.self, from: data) else {
            return CatalogPage(total: 0, data: [])
        }
        return page
    }

    private func fixtureSubject(_ entry: CatalogSubject) -> Subject? {
        let templates = app.library.subjects
        guard !templates.isEmpty else { return nil }
        let template = templates[entry.id % templates.count]
        guard let data = try? JSONEncoder().encode(template),
              var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        json["id"] = "bgm-\(entry.id)"
        json["bgmSubjectId"] = entry.id
        json["title"] = entry.name_cn ?? entry.name
        json["originalTitle"] = entry.name
        json["year"] = Int((entry.date ?? "").prefix(4)) ?? 0
        json["season"] = entry.platform ?? "TV"
        // The demo rows carry their own follow state; a catalog row must not
        // look "watched" just because its template was.
        json["followState"] = "planned"
        json["tagline"] = [entry.date, entry.platform].compactMap { $0 }.joined(separator: " · ")
        if let score = entry.rating?.score { json["rating"] = score }
        guard let encoded = try? JSONSerialization.data(withJSONObject: json),
              let subject = try? JSONDecoder().decode(Subject.self, from: encoded) else { return nil }
        app.catalogSubjects[subject.id] = subject
        return subject
    }

    private static func fixtureMode() -> CatalogFixtureGate.Mode {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--demo-catalog-empty") { return .empty }
        if arguments.contains("--demo-catalog-fail-first") { return .failFirst }
        if arguments.contains("--demo-catalog-fail-more") { return .failMore }
        if arguments.contains("--demo-catalog-slow") { return .slow }
        if arguments.contains("--demo-catalog-window") { return .window }
        return .normal
    }
    #endif
}

#if DEBUG
/// One-shot switch for the fixture catalogue's failure states. An actor keeps
/// the "fail once" state correct even though the fetch closure is `@Sendable`.
actor CatalogFixtureGate {
    enum Mode: Sendable { case normal, empty, failFirst, failMore, slow, window }
    private let mode: Mode
    private var served = 0
    private var failedFirst = false
    private var failedMore = false

    init(mode: Mode) { self.mode = mode }

    func prepare(offset: Int) async throws {
        switch mode {
        case .normal, .empty, .window:
            break
        case .slow:
            try await Task.sleep(for: .seconds(5))
        case .failFirst:
            if !failedFirst {
                failedFirst = true
                throw CatalogError.unavailable
            }
        case .failMore:
            if served >= 1, offset > 0, !failedMore {
                failedMore = true
                throw CatalogError.unavailable
            }
        }
        served += 1
    }
}
#endif
