import Foundation
import Observation
import DokiCore
import DokiAI
import DokiDanmaku
import DokiPlayback


#if DEBUG
private final class DebugUnavailableBangumiTransport: BangumiTransport, @unchecked Sendable {
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        throw URLError(.cannotConnectToHost)
    }
}
#endif

@MainActor
@Observable
public final class AppModel {
    // MARK: Content

    public var manualWatchOverrides: [String: Bool] = [:] {
        didSet {
            guard !isHydrating else { return }
            persistManualWatchOverrides()
            noteManualWatchOverrideActivity(from: oldValue)
        }
    }
    @ObservationIgnored public var catalogGeneration = 0
    @ObservationIgnored public var storedContentStore: ContentSnapshotStore?
    @ObservationIgnored public var storedCatalogDB: DokiCatalogDB?
    @ObservationIgnored public var storedUserDB: DokiUserDB?
    @ObservationIgnored public var lifecycleRefreshSource: String?
    public var resourceFailures: [String: Int] = [:]
    @ObservationIgnored public var resourceRetryAfter: [String: Date] = [:]
    @ObservationIgnored public var pageRefreshIDs: [String: UUID] = [:]
    @ObservationIgnored public var pageRefreshes: [String: Task<Void, Never>] = [:]
    /// Observable mirror of in-flight `pageRefreshes` keys so empty/loading UI can redraw.
    public var activeRefreshKeys: Set<String> = []
    @ObservationIgnored public var pendingPopular: [String]?
    public var searchHistory: [String] = []
    public var artworkCacheBytes = 0
    public var catalogCacheBytes = 0
    public var artworkBudgetMB = ArtworkCacheBudget.defaultMegabytes
    public var syncQueue = AccountIntentQueue()
    public var syncStatus = "尚无待同步操作"
    public var syncBusy = false
    @ObservationIgnored public var directSyncRetryAfter = Date.distantPast
    public var directSyncFailures = 0
    public var directSyncLastError: String?
    public var serviceConfigurationRevision = 0
    public var pendingResolvedRoute: PlaybackRoute?
    public var pendingSourceSelection: DirectSourceSelection?
    @ObservationIgnored public var directPlaybackOrigins: [UUID: DirectPlaybackOrigin] = [:]
    @ObservationIgnored public var subjectMetadataRefresh: [String: Date] = [:]
    @ObservationIgnored public var subjectMetadataTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored public var subjectMetadataTaskTokens: [String: UUID] = [:]
    @ObservationIgnored public var artworkTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored public var artworkTaskTokens: [String: UUID] = [:]
    @ObservationIgnored public var catalogPersistTask: Task<Void, Never>?
    @ObservationIgnored public var episodeStateTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored public var episodeStateTaskTokens: [String: UUID] = [:]
    @ObservationIgnored public var episodeStateForcePending: Set<String> = []
    @ObservationIgnored public var accountRefreshTask: Task<Void, Never>?
    @ObservationIgnored public var accountRefreshTaskToken: UUID?
    @ObservationIgnored public var pendingForceHistory = false
    @ObservationIgnored public var searchGeneration = 0
    @ObservationIgnored public var entitySearchGeneration = 0
    /// First-page results after local/seed alias merge and literal relevance
    /// ranking. Later upstream pages are appended without re-sorting the list.
    public var rankedSearchResults: [Subject] = []
    /// IDs supplied by the local catalog/seed that Bangumi's first page did not
    /// return. They are counted in the header even when upstream total is lower.
    @ObservationIgnored public var searchExtraSubjectIDs: Set<String> = []
    @ObservationIgnored public var activeSearchTypingHistoryEntry: String? = nil
    @ObservationIgnored public var searchHistoryPersistTask: Task<Void, Never>?
    @ObservationIgnored public var isHydrating = false
    /// Monotonic version counter incremented whenever any catalog/collection/discovery
    /// input used by derived getters changes. Keeps expensive computed properties
    /// (`personalInterestProfile`, `discoveryHomepage`, `discoverHeroLineup`,
    /// `allFollowedSubjects`, `libraryCounts`) O(1) across repeated SwiftUI body passes.
    @ObservationIgnored public var derivedStateVersion: Int = 0
    @ObservationIgnored public var cachedAllFollowedSubjects: (version: Int, value: [Subject])?
    @ObservationIgnored public var cachedPersonalInterestProfile: (version: Int, value: InterestProfile)?
    @ObservationIgnored public var cachedDiscoveryHomepage: (version: Int, value: [DiscoveryShelf])?
    @ObservationIgnored public var cachedDiscoverHeroLineup: (version: Int, provisional: Bool, value: [(subject: Subject, badge: String)])?
    @ObservationIgnored public var cachedLibraryCounts: (version: Int, weekday: Int, value: [LibraryFilter: Int])?
    public var artworkChoices: [String: ArtworkCandidate] = [:]
    public var usesFixtures = false {
        didSet {
            derivedStateVersion &+= 1
            if usesFixtures {
                clearDiscoverFreshnessGate()
            }
        }
    }
    public var catalogSubjects: [String: Subject] = [:] {
        didSet {
            catalogSubjectsMutationVersion &+= 1
            derivedStateVersion &+= 1
        }
    }
    @ObservationIgnored public var catalogSubjectsMutationVersion = 0
    @ObservationIgnored var appliedBangumiImageHost: String?
    @ObservationIgnored public var cachedDiscoverGenres: (catalogVersion: Int, libraryCount: Int, usesFixtures: Bool, value: [(genre: DiscoveryGenreEntry, posters: [URL])])?
    /// Series names derived from explicit Bangumi relations, keyed by subject id.
    /// Used by source search only; the subject itself is never renamed.
    @ObservationIgnored public var sourceSeriesHints: [String: SourceSeriesHints] = [:]
    @ObservationIgnored public var sourceSeriesHintLoading: Set<String> = []
    @ObservationIgnored public var sourceSeriesHintFailures: [String: Date] = [:]
    /// Last query that produced a definite page per rule + subject. Kept on
    /// disk so a later episode or relaunch starts with the known-good term.
    @ObservationIgnored public var sourceKeywordHints: [String: SourceKeywordHint] = [:]
    @ObservationIgnored public var sourceKeywordHintsLoaded = false
    public var catalogPicks: [String] = [] {
        didSet { derivedStateVersion &+= 1 }
    }
    public var discoveryShelves: [DiscoveryShelf] = [] {
        didSet { derivedStateVersion &+= 1 }
    }
    public var discoverySectionLayout = DiscoverySectionLayout()
    public var curatedDarkHorseIDs: [String] = [] {
        didSet { derivedStateVersion &+= 1 }
    }
    public var curatedCollectionItems: [String: [String]] = [:]
    public var curatedStudioItems: [String: [String]] = [:]
    public var curatedRankingItems: [String: [String]] = [:]
    public var curatedCreatorAvatars: [Int: URL] = [:]
    public var curationLoading = false
    public var personalShelfPeekIDs: [DiscoveryKind: String] = [:]
    @ObservationIgnored public var discoveryCurationGeneration = 0
    @ObservationIgnored public var discoveryCurationUpdatedAt: Date?
    @ObservationIgnored public var discoveryCurationStudiosAt: Date?
    @ObservationIgnored public var discoveryCurationCreatorsAt: Date?
    @ObservationIgnored public var discoveryCurationLoadedSource: String?
    @ObservationIgnored public var discoveryCurationTask: Task<Void, Never>?
    @ObservationIgnored public var discoveryCurationTaskID: UUID?
    @ObservationIgnored var discoveryCurationIncludesExtended = false
    @ObservationIgnored var lastExtendedCurationAttempt: (source: String, time: Date)?
    @ObservationIgnored public var discoveryCurationFailures = 0
    @ObservationIgnored public var discoveryCurationRetryAfter: Date?
    /// Lazy per-collection card previews for「全部策展特辑」.
    @ObservationIgnored var collectionPreviewTask: Task<Void, Never>?
    @ObservationIgnored var collectionPreviewTaskID: UUID?
    @ObservationIgnored var collectionPreviewAttempts: [String: Date] = [:]
    public var dailyArtworkProofs: [String: DailyArtworkProof] = [:]
    @ObservationIgnored public var dailyArtworkGeneration = 0
    @ObservationIgnored public var dailyArtworkLoadingKey: String?
    public var discoveryLoading = false
    public var discoveryError: String?
    @ObservationIgnored public var discoveryGeneration = 0
    @ObservationIgnored public var discoveryLoadingSource: String?
    @ObservationIgnored public var pendingDiscoveryShelves: [DiscoveryShelf]?
    /// Fingerprint of continue / watching / history seeds for「为你推荐」TTL bypass.
    @ObservationIgnored public var personalDiscoveryFingerprint = ""
    @ObservationIgnored public var personalDiscoveryGeneration = 0
    public var catalogPopular: [String] = [] {
        didSet { derivedStateVersion &+= 1 }
    }
    @ObservationIgnored public var popularIsProvisional = false
    /// True while stale yesterday Discover rankings are withheld for a short
    /// freshness gate window waiting for a fresh popular response.
    public var isDiscoverFreshnessGating = false
    public var discoverFreshnessGateWindow: Duration = .milliseconds(750)
    @ObservationIgnored var stalePopularBackup: [String]?
    @ObservationIgnored var staleDiscoveryShelvesBackup: [DiscoveryShelf]?
    @ObservationIgnored var staleDarkHorseBackup: [String]?
    @ObservationIgnored var restoredCatalogSnapshotUpdatedAt: Date?
    @ObservationIgnored var discoverFreshnessGateTask: Task<Void, Never>?
    public var popularError: String?
    @ObservationIgnored public var popularGeneration = 0
    public var catalogDays: [Int: [String]] = [:] {
        didSet { derivedStateVersion &+= 1 }
    }
    /// bgmlist weekly clocks keyed by Bangumi subject id. This is a separate
    /// optional enhancement: catalog rendering never waits for it and an
    /// unmatched subject simply has no time label.
    public var calendarAirings: [Int: BgmlistAiring] = [:] {
        didSet { derivedStateVersion &+= 1 }
    }
    /// Explicit bgmlist `begin` premiere timestamps keyed by Bangumi subject id
    /// so not-yet-premiered seasonal shows stay out of earlier dates and appear
    /// cleanly in the upcoming premieres section.
    public var calendarBgmlistBeginDates: [Int: Date] = [:] {
        didSet { derivedStateVersion &+= 1 }
    }
    /// Explicit bgmlist `end` timestamps keyed by Bangumi subject id so ended
    /// shows can be hidden from weekly calendar views even when Bangumi `/calendar`
    /// still lists them.
    public var calendarBgmlistEndDates: [Int: Date] = [:] {
        didSet { derivedStateVersion &+= 1 }
    }
    /// Cached raw bgmlist items (for multilingual title cross-matching with AniList).
    @ObservationIgnored public var calendarBgmlistItems: [BgmlistSchedule.Item] = []
    /// Per-episode exact airing timestamps & episode numbers from AniList GraphQL.
    public var calendarAniListSnapshot: AniListScheduleSnapshot? {
        didSet { derivedStateVersion &+= 1 }
    }
    @ObservationIgnored public var cachedAniListScheduleClient: DirectAniListScheduleClient?
    @ObservationIgnored public var calendarAniListIndexCache: (version: Int, map: [String: [AniListAiringEpisode]])?
    /// Bumped whenever `episodeStillRecords` gains or changes a `TMDBAiring`
    /// snapshot so calendar views re-evaluate completion without observing stills.
    public var calendarCompletionRevision: Int = 0 {
        didSet { derivedStateVersion &+= 1 }
    }
    public var calendarTimesUpdatedAt: Date?
    public var calendarTimesError: String?
    public var isLoadingCalendarTimes = false
    @ObservationIgnored public var calendarTimesTask: Task<Void, Never>?
    @ObservationIgnored public var cachedBgmlistClient: DirectBgmlistClient?
    @ObservationIgnored public var calendarCompletionVerifiedAt: [String: Date] = [:]
    @ObservationIgnored public var calendarCompletionTasks: [String: Task<Void, Never>] = [:]
    public var catalogEpisodes: [String: [Episode]] = [:] {
        didSet {
            rebuildEpisodeIndex()
            derivedStateVersion &+= 1
        }
    }
    @ObservationIgnored public var catalogEpisodeIndex: [String: Episode] = [:]
    /// Library episode preload bookkeeping: bounded, throttled, never shown as
    /// loading state on the page.
    @ObservationIgnored public var libraryEpisodeAttempts: [String: Date] = [:]
    @ObservationIgnored public var isRefreshingEpisodes: Set<String> = []
    public var episodeStills: [String: EpisodeStillSnapshot] = [:]
    /// TMDB show-level still gallery keyed by subject. This is intentionally a
    /// separate pipeline from episode stills: only `/images` backdrops enter it.
    public var subjectStills: [String: [SubjectStill]] = [:]
    /// In-flight gallery requests so the wall can avoid duplicate work.
    public var loadingStillSubjectIDs: Set<String> = []
    @ObservationIgnored var subjectStillKeys: [String: String] = [:]
    @ObservationIgnored var subjectStillInflightKeys: [String: String] = [:]
    @ObservationIgnored var subjectStillRevisions: [String: UUID] = [:]
    /// In-flight / completed iPhone home hero portrait resolution so the hero
    /// can wait in the Cel stage instead of flashing the Bangumi cover.
    public var preparingDiscoveryPortraitIDs: Set<String> = []
    public var discoveryPortraitAttemptedIDs: Set<String> = []
    /// Text-free TMDB portrait used by the iPhone detail hero when the
    /// show-level discovery portrait cannot be resolved. Separate from
    /// `heroPortraitURL` so the home hero keeps its own mapping.
    public var detailPortraits: [String: URL] = [:]
    public var loadingDetailPortraitSubjectIDs: Set<String> = []
    public var detailPortraitAttemptedSubjectIDs: Set<String> = []
    @ObservationIgnored var detailPortraitKeys: [String: String] = [:]
    @ObservationIgnored var detailPortraitInflight: [String: String] = [:]
    @ObservationIgnored var detailPortraitRevisions: [String: UUID] = [:]
    /// Shared detail hero (wide + portrait) resolved from the public map and
    /// TMDB's text-free image sets. Kept separately from the home hero so the
    /// home carousel's mapping is never overwritten.
    public var detailHeroArtworks: [String: DetailHeroArtwork] = [:]
    /// Subjects whose hero resolution reached a definitive result this
    /// session (canonical wide, or confirmed no usable wide). Transient
    /// failures intentionally stay out of this set so a later request retries.
    public var detailHeroSettledSubjectIDs: Set<String> = []
    public var detailHeroFailedSubjectIDs: Set<String> = []
    public var loadingDetailHeroSubjectIDs: Set<String> = []
    @ObservationIgnored var detailHeroKeys: [String: String] = [:]
    @ObservationIgnored var detailHeroInflight: [String: String] = [:]
    @ObservationIgnored var detailHeroRevisions: [String: UUID] = [:]
    /// Thick still metadata (language / mapRef / newest air date) keyed by subject.
    @ObservationIgnored public var episodeStillRecords: [String: EpisodeStillRecord] = [:]
    /// Observed TMDB overview cache so poster preview can refresh when Bangumi
    /// synopsis is empty. `episodeStillRecords` stays ignored to avoid still thrash.
    public var tmdbOverviewBySubject: [String: String] = [:]
    /// Season- or movie-specific TMDB overview when available.
    public var tmdbSeasonOverviewBySubject: [String: String] = [:]
    /// Whole-show TMDB overview; used as Chinese fallback when season overview is absent.
    public var tmdbShowOverviewBySubject: [String: String] = [:]
    /// Observed per-episode TMDB overviews keyed by subjectID → bgmEpisodeId.
    public var tmdbEpisodeOverviewsBySubject: [String: [Int: String]] = [:]
    /// Observed per-episode TMDB titles keyed by subjectID → bgmEpisodeId.
    public var tmdbEpisodeTitlesBySubject: [String: [Int: String]] = [:]
    /// Observed localized TMDB promotional tagline keyed by subjectID.
    public var tmdbTaglineBySubject: [String: String] = [:]
    /// Independent persistent TMDB overview / show overview / tagline records
    /// keyed by subjectID, hydrated from SQLite on cold start.
    public var subjectEnrichments: [String: SubjectTMDBEnrichment] = [:]
    /// Subjects whose viewport enrichment request is currently in flight.
    public var enrichingSynopsisSubjectIDs: Set<String> = []
    /// Subjects whose enrichment pass reached a definitive result this session.
    public var synopsisEnrichmentSettledIDs: Set<String> = []
    @ObservationIgnored public var subjectEnrichmentTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored public var subjectEnrichmentTokens: [String: UUID] = [:]
    @ObservationIgnored public var subjectEnrichmentFailures: [String: Date] = [:]
    @ObservationIgnored var subjectEnrichmentRetryCooldown: TimeInterval = 20
    @ObservationIgnored var subjectEnrichmentGate = SubjectEnrichmentConcurrencyGate(limit: 4)
    @ObservationIgnored public var episodeArtworkRevisions: [String: UUID] = [:]
    /// Shared Bangumi episode list for detail + stills (one in-flight task per subject).
    @ObservationIgnored public var episodeListTasks: [String: Task<[CatalogEpisode], any Error>] = [:]
    @ObservationIgnored var episodeListRefreshedAt: [String: Date] = [:]
    /// Observable in-flight episode fetch IDs so detail views reliably render loading skeletons
    /// even when `loadDetail` is invoked directly rather than via `refreshResource`.
    public var loadingEpisodeSubjectIDs: Set<String> = []
    /// Subjects whose Bangumi `/v0/episodes` definitively returned 200 OK with 0 rows (15m cooldown).
    public var confirmedEmptyEpisodeSubjects: [String: Date] = [:]
    /// Per-subject episode fetch error message when no local episodes are cached yet.
    public var episodeLoadFailures: [String: String] = [:]
    /// Runtime-only provisional episodes synthesized when Bangumi is unreachable (never persisted to SQLite).
    public var provisionalEpisodesBySubject: [String: [Episode]] = [:]
    /// Runtime-only TMDB stills for provisional fallback episodes, keyed by subjectID → provisional episode.id.
    public var provisionalEpisodeStills: [String: [String: URL]] = [:]
    /// Wait budget before optimistically presenting prewarmed TMDB fallback episodes when Bangumi is slow.
    @ObservationIgnored public var tmdbFastFallbackDelay: Duration = .milliseconds(350)
    /// Optional injected reverse-map lookup for TMDB anime search / trending
    /// fallback. Defaults to `PublicArtworkMap.shared.lookupBangumiIDs`.
    @ObservationIgnored public var tmdbBangumiLookup: (@Sendable (String, Int) async -> [Int])?
    @ObservationIgnored public var heroPrewarmTask: Task<Void, Never>?
    @ObservationIgnored public var hoverPrewarmTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored public var hoverArtworkTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored public var optimisticPlayTask: Task<Void, Never>?
    @ObservationIgnored var creditRequestsInFlight: Set<String> = []
    public var loadingCreditSubjectIDs: Set<String> = []
    public var detailLowerPreparingSubjectIDs: Set<String> = []
    /// Maps subjectID → catalogReadIdentity once the initial lower-sections
    /// coalescing window opens, preventing frame-0 fake-bottom flicker on new visits
    /// while keeping revisits instantaneous.
    public var detailLowerSettledIdentities: [String: String] = [:]
    @ObservationIgnored public var detailLowerAggregationWindow: Duration = .milliseconds(1200)
    /// Continue shelves warm one still per subject without waiting for detail.
    @ObservationIgnored public var continueStillTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored public var detailStillPrefetchRevisions: [String: UUID] = [:]
    @ObservationIgnored public var detailStillDecodeRevisions: [String: UUID] = [:]
    @ObservationIgnored public var detailStillDecodeTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored public var detailSecondaryPrefetchRevisions: [String: UUID] = [:]
    /// Coalesced TMDB season batches so detail Observation does not thrash handoff.
    @ObservationIgnored public var pendingEpisodeStillMerges: [String: [Int: URL]] = [:]
    @ObservationIgnored public var episodeStillMergeTasks: [String: Task<Void, Never>] = [:]
    public var catalogError: String?
    public var bangumiCircuitState: BangumiCircuitState = .closed
    public var bangumiCircuitRetryAfter: Date? = nil
    public var isProbingBangumiRecovery = false
    public var directSourceSearchResults: [DirectSourceSearchResult] = []
    public var isSearchingDirectSources = false
    public var directSourceSearchQuery: String = ""
    public var directSourceSearchError: String? = nil
    @ObservationIgnored public var directSourceSearchGeneration = 0
    @ObservationIgnored public var directSourceResultEntries: [String: DirectSourceSearchResult] = [:]
    public var tmdbFallbackRecommendationIDs: [String: [String]] = [:]
    public var syncedCollectionRecords: [String: SyncedCollectionStatePayload] = [:]
    public var syncedWatchedRecords: [String: SyncedWatchedEpisodePayload] = [:]
    public var detailErrors: [String: String] = [:]
    public var characterCredits: [String: [CatalogCredit]] = [:]
    public var staffCredits: [String: [CatalogCredit]] = [:]
    public var subjectInfoboxStudios: [String: [String]] = [:]
    public var creditErrors: [String: String] = [:]
    public var subjectComments: [String: CatalogCommentFeed] = [:]
    public var subjectSeries: [String: CatalogSeriesCursor] = [:]
    public var subjectRecommendations: [String: CatalogRecommendationFeed] = [:]
    /// Tag-search fallback for titles whose Bangumi recommendation feed is
    /// empty. Kept separate so pagination of the editorial feed stays correct.
    public var similarFallbacks: [String: [CatalogSubject]] = [:]
    public var relatedErrors: [String: String] = [:]
    public var loadingRelated: Set<String> = []
    @ObservationIgnored public var relatedSources: [String: String] = [:]
    @ObservationIgnored public var similarFallbackLoaded: Set<String> = []
    @ObservationIgnored public var relatedRevisions: [String: UUID] = [:]
    public var commentErrors: [String: String] = [:]
    public var loadingComments: Set<String> = []
    @ObservationIgnored public var commentSources: [String: String] = [:]
    @ObservationIgnored public var commentRevisions: [String: UUID] = [:]
    @ObservationIgnored public var directAccount: DirectBangumiClient
    @ObservationIgnored public let directLogin: DirectBangumiLogin
    @ObservationIgnored public var onlineSource = OnlineSourceClient()
    @ObservationIgnored public lazy var playbackCoordinator = OnlinePlaybackCoordinator(client: onlineSource)
    /// Run-scoped 番剧库 state (conditions, loaded rows, cursor). Kept on the
    /// app model so leaving the tab and coming back preserves the browse.
    @ObservationIgnored public var storedCatalogBrowser: CatalogLibraryModel?
    public var catalogBrowser: CatalogLibraryModel {
        if let storedCatalogBrowser { return storedCatalogBrowser }
        let browser = CatalogLibraryModel(app: self)
        storedCatalogBrowser = browser
        return browser
    }
    /// Read-only connection checks for TMDB / 弹弹play. Stored on the app model
    /// so the last result survives navigation between the service pages.
    @ObservationIgnored public lazy var serviceChecks = ServiceConnectionCheckModel()
    public var automaticPlaybackStatus = "正在查找本集可用线路"
    public var playbackCandidates: [OnlinePlaybackCandidate] = []
    /// Raw site pages retained with their title/episode verdicts, including
    /// probable and conflicting candidates that must not autoplay.
    public var playbackMatches: [OnlinePlaybackMatch] = []
    public var playbackMatchEpisodeID: String?
    public var sourceSearchOutcomes: [String: SourceSearchOutcome] = [:]
    public var sourceSearchStates: [String: String] = [:]
    public var automaticPlaybackError: String?
    public var automaticPlaybackBusy = false
    @ObservationIgnored public var playbackSearchGeneration = UUID()
    public var preferredOnlineRules: [String] = []
    public var subjectSourceBindings: [String: DirectSubjectSourceBinding] = [:] { didSet {
        guard !isHydrating else { return }
        if let data = try? JSONEncoder().encode(subjectSourceBindings) { defaults.set(data, forKey: "doki.source.subject-bindings.v1") }
    } }
    @ObservationIgnored public let activeBuiltInConfig: DokiBuiltInConfig
    @ObservationIgnored public var directTMDB: DirectTMDBClient?
    @ObservationIgnored public var directDanmaku: (any DirectDanmakuProviding)?
    @ObservationIgnored public var studioLogoResolver: StudioLogoResolver?
    /// personID → latin aliases from Bangumi's infobox, fetched once per studio
    /// so a CJK-named company can still be found in TMDB.
    @ObservationIgnored var studioAliasCache: [Int: [String]] = [:]
    /// personID → TMDB company-logo URL resolved after the Bangumi entries were
    /// built. Observable so the shelf and studio page swap their logos live.
    public var studioLogoOverrides: [Int: URL] = [:]
    @ObservationIgnored var studioLogoRequested = Set<Int>()
    @ObservationIgnored public var serviceCredentials = TVServiceCredentials()
    public var directAccountID: Int?
    public var remoteEpisodeStates: [String: Bool] = [:] {
        didSet {
            guard !isHydrating else { return }
            persistRemoteEpisodeStates()
        }
    }
    public var remoteEpisodeStatesFetchedAt: [String: Date] = [:] {
        didSet {
            guard !isHydrating else { return }
            persistRemoteEpisodeStatesFetchedAt()
        }
    }
    @ObservationIgnored public var syncRetryTask: Task<Void, Never>?
    public var onlineRules: [OnlineSourceRule] = [] {
        didSet { sourceRulesSignature = onlineRules.map(\.cacheIdentity).joined(separator: "|") }
    }
    @ObservationIgnored public var sourceRulesSignature = ""
    public var sourceError: String?
    public var sourceSelection: DirectSourceSelection?
    public var sourceBindings: [String: DirectSourceBinding] = [:] { didSet {
        guard !isHydrating else { return }
        if let data = try? JSONEncoder().encode(sourceBindings) { defaults.set(data, forKey: "doki.source.bindings.v1") }
    } }
    public var manualMemories: [String: ManualSourceMemory] = [:] { didSet {
        guard !isHydrating else { return }
        if let data = try? JSONEncoder().encode(manualMemories) { defaults.set(data, forKey: "doki.manual-memory.v1") }
    } }
    public var rememberManualSelection = true { didSet {
        guard !isHydrating else { return }
        defaults.set(rememberManualSelection, forKey: "doki.remember-manual.v1")
        if !applyingRemotePreferences {
            markSourcePolicyPreferenceDirty()
        }
    } }
    public var maintainedRules: [OnlineSourceRule] = []
    public var sourceSubscriptions: [SourceSubscription] = []
    public var subscriptionRulesByID: [String: [OnlineSourceRule]] = [:]
    public var isRefreshingSourceSubscriptions = false
    public var pendingDeepLinkSubscription: PendingSourceSubscription? = nil
    public var episodeSourceChecks: [String: EpisodeSourceCheck] = [:]
    public var episodeFailedRuleIDs: [String: Set<String>] = [:]
    public var sourceAuditRunning = false
    public var sourceAuditMayUseNetwork = true
    public var sourceAuditPriorityRequested = false
    public var sourceAuditKey: String?
    public var sourceAuditRuleCount = 0
    @ObservationIgnored public var sourceAuditGeneration = UUID()
    @ObservationIgnored public var sourceAuditTask: Task<Void, Never>?
    @ObservationIgnored public var sourceAuditCache: [String: SourceAuditCacheEntry] = [:]
    public var sourceQualityRevision = 0
    public var sourceHealth: [String: SourceHealth] = [:] { didSet {
        sourceQualityRevision &+= 1
        guard !isHydrating else { return }
        scheduleSourceHealthPersist()
    } }
    @ObservationIgnored private var sourceHealthPersistTask: Task<Void, Never>?
    public var disabledOnlineRuleIDs: Set<String> = [] { didSet {
        guard !isHydrating else { return }
        defaults.set(Array(disabledOnlineRuleIDs), forKey: "doki.sources.disabled.v1")
        if !applyingRemotePreferences {
            markSourcePolicyPreferenceDirty()
        }
    } }
    /// Rules whose UA-only direct playback failed once and needed the proxy.
    /// Remembering this avoids a guaranteed failed first attempt on every play.
    public var proxyRequiredRuleIDs: Set<String> = [] { didSet {
        guard !isHydrating else { return }
        defaults.set(Array(proxyRequiredRuleIDs.sorted()).prefix(80).map { $0 }, forKey: "doki.source.proxy-required.v1")
    } }
    public var sourceBusy = false
    @ObservationIgnored public var sourceGeneration = 0
    @ObservationIgnored public var automaticallyMarkedSessions: Set<UUID> = []
    public var danmakuOffsets: [String: DanmakuSourceOffset] = [:] {
        didSet {
            guard !isHydrating else { return }
            if let data = try? JSONEncoder().encode(danmakuOffsets) {
                defaults.set(data, forKey: "doki.danmaku.offsets.v2")
            }
        }
    }
    public var realTimelines: [String: DanmakuTimeline] = [:]
    /// Mapping revision that produced `realTimelines[id]`. A confirmed mapping
    /// alone is not enough: after the user picks another match, the old
    /// timeline must not be rendered while the new one loads (or if it fails).
    @ObservationIgnored public var danmakuTimelineRevisions: [String: Int] = [:]
    /// Timelines loaded from installed offline packs (MP4 + danmaku snapshot).
    public var offlinePackTimelines: [String: DanmakuTimeline] = [:]
    public var offlinePackRevision = 0
    @ObservationIgnored public var cachedOfflinePacks: [OfflinePackManifest]?
    @ObservationIgnored public var cachedOfflinePackRoot: String?
    @ObservationIgnored public var cachedOfflineEpisodeIDs: Set<String> = []
    public var offlineDownloadProgress: [String: Double] = [:]
    public var activeOfflineDownloads: Set<String> = []
    @ObservationIgnored public var offlineDownloadTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored public var offlineBatchTask: Task<Void, Never>?
    public var danmakuLoading: Set<String> = []
    public var danmakuRevision = 0
    public var realDanmakuCandidates: [String: [DanmakuCandidate]] = [:]
    public var danmakuErrors: [String: String] = [:]
    public var danmakuCacheBytes = 0
    @ObservationIgnored public var danmakuRequests: [String: UUID] = [:]
    @ObservationIgnored public var playerDanmakuEnableRequests: Set<String> = []
    public var accountStatus: HubAccountStatus?
    public var accountError: String?
    /// Cached profile is the account identity for local history even when the
    /// network is unavailable. Token presence alone is not enough to render a
    /// history row: the account must have been validated at least once.
    public var cachedAccount: CachedBangumiAccount?
    public var accountScope: String?
    public var accountSessionExpired = false
    public var bangumiGuestMode = false {
        didSet {
            guard !isHydrating else { return }
            defaults.set(bangumiGuestMode, forKey: "doki.account.guest.v1")
        }
    }
    /// Keychain itself is outside SwiftUI observation. Bump this revision when
    /// the Bangumi token is saved or cleared so the local-first launch gate
    /// reevaluates without adding a blocking authentication state.
    public var bangumiCredentialRevision = 0
    /// Subject collection type (1...5) by `bgm-<id>`, per account. This keeps
    /// the collection badge and "在看/看过" state visible offline.
    public var accountCollectionTypes: [String: Int] = [:] {
        didSet {
            derivedStateVersion &+= 1
            guard !isHydrating else { return }
            persistAccountCollectionTypes()
        }
    }
    /// Bangumi self rating 0...10 by subject id. Used by InterestProfile affinity.
    public var accountCollectionRates: [String: Int] = [:] {
        didSet {
            derivedStateVersion &+= 1
            guard !isHydrating else { return }
            persistAccountCollectionRates()
        }
    }
    /// User-typed Bangumi collection tags from the collection record (may be empty `[]`).
    public var accountCollectionTags: [String: [String]] = [:] {
        didSet {
            derivedStateVersion &+= 1
            guard !isHydrating else { return }
            persistAccountCollectionTags()
        }
    }
    /// Bangumi subject community tags (with vote counts) from collection SlimSubject or subject detail.
    public var accountSubjectTags: [String: [CatalogSubject.Tag]] = [:] {
        didSet {
            derivedStateVersion &+= 1
            guard !isHydrating else { return }
            persistAccountSubjectTags()
        }
    }
    /// Bangumi canonical `meta_tags` per subject when fetched from subject detail.
    public var accountSubjectMetaTags: [String: [String]] = [:] {
        didSet {
            guard !isHydrating else { return }
            persistAccountSubjectMetaTags()
        }
    }
    /// Collection `updated_at` timestamps for InterestProfile recency decay and incremental episode sync.
    public var accountCollectionUpdatedAt: [String: Date] = [:] {
        didSet {
            derivedStateVersion &+= 1
            guard !isHydrating else { return }
            persistAccountCollectionUpdatedAt()
        }
    }
    /// Bangumi watched-episode counts (`ep_status`) returned by `/v0/users/{user}/collections`,
    /// enabling immediate library progress display and incremental `episodeStates` delta fetching.
    public var accountCollectionEpStatus: [String: Int] = [:] {
        didSet {
            derivedStateVersion &+= 1
            guard !isHydrating else { return }
            persistAccountCollectionEpStatus()
        }
    }
    /// Seed IDs already shown in「因为你喜欢」rows; wraps when the pool is exhausted.
    public var personalSeedHistory: Set<String> = [] {
        didSet {
            guard !isHydrating else { return }
            persistPersonalSeedHistory()
        }
    }
    /// Last seed IDs painted on seedForYou / seedForYouB (soft refresh keeps them).
    public var personalDisplayedSeedIDs: [String] = [] {
        didSet {
            guard !isHydrating else { return }
            persistPersonalDisplayedSeedIDs()
        }
    }
    /// Within-pool day/foreground salt so the same seed row can reshuffle picks.
    public var personalRowSalt: Int = 0 {
        didSet {
            guard !isHydrating else { return }
            persistPersonalRowSalt()
        }
    }
    /// Next personal refresh should advance seed rows (cold start / force).
    @ObservationIgnored public var personalSeedNeedsRotate = true
    public var historyRefreshAt: Date?
    public var historyRefreshing = false
    public var historyError: String?
    public var historyFocusID: String?
    /// Debug-only fixture account (`--demo-account`). It never talks to
    /// Bangumi because there is no token; it only exercises the signed-in UI.
    public var demoAccountID: Int?
    public var accountCollectionIDs: Set<String> = [] {
        didSet { derivedStateVersion &+= 1 }
    }
    /// Hub the cached collection IDs belong to. Cached rows stay visible while
    /// the Hub is unreachable, but never migrate to a different Hub address.
    @ObservationIgnored public var accountCollectionHub: String?
    public var accountGeneration = 0
    public var artworkMapIDs: Set<String> = []
    public var artworkResults: [String: CatalogArtwork] = [:]
    public var remoteSearchResults: [Subject] = []
    public var searchError: String?
    public var isSearching = false
    public var searchTotal = 0
    public var searchOffset = 0
    public var completedSearchQuery = ""
    public var searchScope: SearchScope = .all
    public var entitySearchResults: [SearchEntityResult] = []
    public var isSearchingEntities = false
    public var entitySearchError: String?
    public var entitySearchTotal = 0
    public var entitySearchOffset = 0
    public var completedEntitySearchKey = ""
    public var aiSearchResults: [AISearchResultItem] = []
    public var aiSearchSummary: String?
    public var isSearchingAI = false
    public var aiSearchError: String?
    public var completedAISearchKey = ""
    @ObservationIgnored public var aiSearchGeneration = 0
    public var library: DemoLibrary {
        didSet { derivedStateVersion &+= 1 }
    }
    public var progress: ProgressBook {
        didSet {
            guard !isHydrating else { return }
            scheduleProgressPersist()
        }
    }
    static let hiddenContinueWatchingKey = "doki.continueWatching.hidden.v1"
    var hiddenContinueWatching: [String: Date] = [:]
    public var followOverrides: [String: Subject.FollowState] {
        didSet {
            derivedStateVersion &+= 1
            guard !isHydrating else { return }
            persistFollowOverrides()
        }
    }
    /// Local timestamps of follow/watch changes made on this device. Merged
    /// into 「最近活动」 so local edits reorder immediately before the next
    /// Bangumi collection refresh.
    public var followChangedAt: [String: Date] = [:] {
        didSet {
            guard !isHydrating else { return }
            persistFollowChangedAt()
        }
    }
    /// Stores continuity timestamps in one tiny box so `AppModel` avoids extra
    /// per-property initializer slots in its SIL graph.
    private final class ContinuityTimestampBox {
        var collectionStateChangedAt: [String: Date] = [:]
        var manualWatchChangedAt: [String: Date] = [:]
    }
    @ObservationIgnored private let continuityTimestamps = ContinuityTimestampBox()
    public var collectionStateChangedAt: [String: Date] {
        get { continuityTimestamps.collectionStateChangedAt }
        set {
            continuityTimestamps.collectionStateChangedAt = newValue
            guard !isHydrating else { return }
            persistCollectionStateChangedAt()
        }
    }
    public var manualWatchChangedAt: [String: Date] {
        get { continuityTimestamps.manualWatchChangedAt }
        set {
            continuityTimestamps.manualWatchChangedAt = newValue
            guard !isHydrating else { return }
            persistManualWatchChangedAt()
        }
    }
    /// Device-local airing-reminder opt-outs. Kept separate from the Bangumi
    /// collection state so turning a reminder off never rewrites "在看".
    public var reminderOverrides: [String: Bool] = [:] {
        didSet { persistReminderOverrides() }
    }
    /// Runtime notification permission state. Defaults to true so non-iOS tests
    /// and first launch keep the watching-based default; the iOS scheduler
    /// refreshes the real value at launch.
    public var airingRemindersAuthorized = true
    public var sources: [SourceProvider]
    public var enabledSourceIDs: Set<String> {
        didSet { persistSources() }
    }
    public var selectedSourceID: String {
        didSet { defaults.set(selectedSourceID, forKey: Keys.selectedSource) }
    }

    // MARK: Navigation and focus

    public var selectedTab: AppTab = .discover {
        didSet {
            // Leaving Discover clears the shelf-browsing flag so a later return
            // can publish pending popular/recommendation rows (ADR-045 safe entry).
            if oldValue == .discover, selectedTab != .discover {
                discoverBrowsingShelf = false
            }
        }
    }
    public var discoverPath: [AppRoute] = []
    public var catalogPath: [AppRoute] = []
    public var libraryPath: [AppRoute] = []
    public var calendarPath: [AppRoute] = []
    public var searchPath: [AppRoute] = []
    public var profilePath: [AppRoute] = []
    public var settingsPath: [AppRoute] = []
    @ObservationIgnored public var activePlaybackRouteID: UUID?
    @ObservationIgnored var activePlaybackHomeScope: String?
    @ObservationIgnored var activePlaybackBangumiScope: String?
    public var playerRoute: PlaybackRoute? {
        didSet {
            activePlaybackRouteID = playerRoute?.id
            if oldValue?.id != playerRoute?.id {
                activePlaybackHomeScope = homeSyncStorageScope
                activePlaybackBangumiScope = accountScope
            }
        }
    }

    public var navigationPresentationID = 0
    public var navigationExpanded = false {
        didSet { if navigationExpanded && !oldValue { navigationPresentationID += 1 } }
    }
    public var discoverHeroVisible = true
    public var rootHeaderVisible: [AppTab: Bool] = [:]
    public var discoverBrowsingShelf = false
    public var discoverShelfPreviewID: String?
    public var discoverShelfPreviewVisible = false
    public var discoverShelfPreviewProgress = 0.0
    public var discoverHeroDirection = 1
    public var discoverHeroID: String?
    public var transitionSourceID: String?
    public var discoverFocusID: String?
    public var catalogFocusID: String?
    /// The work whose backdrop stage is open on the catalogue page. It is the
    /// page's second browse state, not a separate screen: the same wall row
    /// stays focused underneath. Kept on the model so a detail push, the
    /// sidebar or a tab switch returns to the same work and stage.
    public var catalogPreviewID: String?
    /// Root poster previews survive a detail push and a sidebar/tab round trip.
    public var posterPreviewIDs: [AppTab: String] = [:]
    public var searchRestoresPosterFocus = false
    public var pendingCatalogPreviewIndex: Int?
    public var libraryFocusID: String?
    /// Last focused poster per category, so leaving and re-entering a category
    /// restores the same work instead of the first card of a shared row.
    public var libraryCategoryFocus: [LibraryFilter: String] = [:]
    public var calendarFocusID: String?
    /// Last focused poster per day key (yyyy-MM-dd); the seven-day rail can be
    /// moved quickly, and each day returns to its own work.
    public var calendarFocusByDay: [String: String] = [:]
    public var searchFocusID: String?
    public var searchUIIsActive = false
    public var profileFocusID: String?

    // MARK: Filters and calendar

    public var libraryFilter: LibraryFilter = .all
    public var librarySort: LibrarySort = .activity {
        didSet { defaults.set(librarySort.rawValue, forKey: "doki.library.sort.v1") }
    }
    public var librarySortSheetPresented = false
    public var selectedCalendarDate: Date
    public var searchQuery: String = ""

    // MARK: Hub and preferences

    public var hubURLString: String {
        didSet { defaults.set(hubURLString, forKey: Keys.hubURL) }
    }
    public var hubState: HubConnectionState
    public var bangumiRouteMode: BangumiRouteMode = .cloud {
        didSet { persistBangumiRoute() }
    }
    public var bangumiCustomRoot: String = "" {
        didSet { persistBangumiRoute() }
    }
    public var tmdbRelayHost: String = "" {
        didSet { persistTMDBRelayHost() }
    }
    public var hasBuiltInTMDB: Bool { activeBuiltInConfig.hasBuiltInTMDB }
    public var hasBuiltInDanmaku: Bool { activeBuiltInConfig.hasBuiltInDanmaku }
    public var hasBuiltInBangumiRoot: Bool { activeBuiltInConfig.hasBuiltInBangumiRoot }
    public var builtInProfile: DokiBuiltInConfig.Profile { activeBuiltInConfig.profile }
    public var effectiveBangumiCustomRoot: String? {
        if let user = BangumiRoute.normalizedRoot(bangumiCustomRoot) {
            return user
        }
        return activeBuiltInConfig.bangumiCustomRoot
    }
    public var isUsingBuiltInBangumiRoot: Bool {
        BangumiRoute.normalizedRoot(bangumiCustomRoot) == nil && activeBuiltInConfig.bangumiCustomRoot != nil
    }
    public var bangumiAccelerationSummary: String {
        if let user = BangumiRoute.normalizedRoot(bangumiCustomRoot) {
            return "自建 \(user)"
        }
        if activeBuiltInConfig.bangumiCustomRoot != nil {
            return "内置云端加速"
        }
        return "官方默认"
    }
    public var tmdbRelaySummary: String {
        if !tmdbRelayHost.isEmpty { return tmdbRelayHost }
        if tmdbConfigurationState == .builtIn { return "内置云端加速" }
        return "官方直连"
    }
    public var bangumiRouteLabel: String = ""
    public var bangumiRouteLatencyMilliseconds: Int?
    public internal(set) var bangumiRouteRevision: Int = 0
    @ObservationIgnored public let bangumiRoutePolicy: BangumiRoutePolicy
    public func bangumiSubjectWebURL(for subjectID: Int) -> URL? {
        guard subjectID > 0, let canonical = URL(string: "https://bgm.tv/subject/\(subjectID)") else { return nil }
        return bangumiRoutePolicy.preferredWebURL(for: canonical)
    }
    public var appearanceMode: AppearanceMode {
        didSet { defaults.set(appearanceMode.rawValue, forKey: Keys.appearance) }
    }
    /// Empty = follow system Locale (izuko). Stored so Observation refreshes the settings row.
    public var tmdbLanguageOverride: String = "" {
        didSet {
            let normalized = tmdbLanguageOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            if normalized.isEmpty {
                defaults.removeObject(forKey: Keys.tmdbLanguage)
            } else {
                defaults.set(TMDBLanguage.normalized(normalized), forKey: Keys.tmdbLanguage)
            }
        }
    }
    /// TMDB request language. Empty override follows the system Locale;
    /// changing clears in-memory still snapshots so detail reloads under the new gate.
    public var tmdbLanguageFollowsSystem: Bool {
        tmdbLanguageOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    public var tmdbLanguage: String {
        get { TMDBLanguage.preferred(override: tmdbLanguageOverride) }
        set {
            let previous = tmdbLanguage
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let stored = (trimmed.isEmpty || trimmed == "system")
                ? ""
                : TMDBLanguage.normalized(trimmed)
            tmdbLanguageOverride = stored
            guard tmdbLanguage != previous else { return }
            episodeStills = [:]
            provisionalEpisodeStills = [:]
            episodeStillRecords = [:]
            subjectStills = [:]
            subjectStillKeys = [:]
            subjectStillRevisions = [:]
            detailPortraits = [:]
            detailPortraitKeys = [:]
            detailPortraitRevisions = [:]
            detailPortraitAttemptedSubjectIDs = []
            preparingDiscoveryPortraitIDs = []
            discoveryPortraitAttemptedIDs = []
            detailHeroArtworks = [:]
            detailHeroKeys = [:]
            detailHeroRevisions = [:]
            detailHeroSettledSubjectIDs = []
            detailHeroFailedSubjectIDs = []
            tmdbOverviewBySubject = [:]
            tmdbSeasonOverviewBySubject = [:]
            tmdbShowOverviewBySubject = [:]
            tmdbEpisodeOverviewsBySubject = [:]
            tmdbEpisodeTitlesBySubject = [:]
            tmdbTaglineBySubject = [:]
            for task in subjectEnrichmentTasks.values { task.cancel() }
            subjectEnrichmentTasks = [:]
            subjectEnrichmentTokens = [:]
            subjectEnrichmentFailures = [:]
            subjectEnrichmentGate = SubjectEnrichmentConcurrencyGate(limit: 4)
            subjectEnrichments = [:]
            enrichingSynopsisSubjectIDs = []
            synopsisEnrichmentSettledIDs = []
            hydrateSubjectEnrichmentsFromCatalogDB()
            serviceConfigurationRevision += 1
        }
    }
    public var tmdbLanguageTitle: String {
        if tmdbLanguageFollowsSystem {
            return "跟随系统（\(TMDBLanguage.fromLocale())）"
        }
        return TMDBLanguage.options.first { $0.code == tmdbLanguage }?.title ?? tmdbLanguage
    }
    /// TMDB subject overview from the stills pass; Bangumi synopsis stays primary.
    public func tmdbSubjectOverview(for subjectID: String) -> String? {
        if let cached = tmdbOverviewBySubject[subjectID], !cached.isEmpty { return cached }
        let record = episodeStillRecords[subjectID]
        return record?.subjectOverview ?? record?.showOverview
    }
    /// Localized TMDB title for non-Chinese languages only.
    public func tmdbSubjectTitle(for subjectID: String) -> String? {
        guard TMDBLanguage.prefersLocalizedText(tmdbLanguage) else { return nil }
        return episodeStillRecords[subjectID]?.subjectTitle
    }
    /// Localized TMDB promotional tagline for the detail page, if TMDB provides one.
    public func tmdbTagline(for subjectID: String) -> String? {
        if let cached = tmdbTaglineBySubject[subjectID]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !cached.isEmpty {
            return cached
        }
        return episodeStillRecords[subjectID]?.tagline
    }
    /// Raw Bangumi / TMDB promotional tagline without AI translation overlay.
    /// Used as the canonical `sourceText` for AI translation pills and cache hashing.
    public func rawDisplayTagline(for subject: Subject) -> String? {
        tmdbTagline(for: subject.id)
    }
    /// Promotional tagline shown on the subject detail page when TMDB provides one,
    /// transparently surfacing any active cached AI Chinese translation.
    public func displayTagline(for subject: Subject) -> String? {
        guard let raw = rawDisplayTagline(for: subject) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              AITranslationLanguageDetector.needsTranslation(trimmed, shortTitleMode: true) else {
            return raw
        }
        if ai.isShowingTranslatedMetadata(
            entityType: .subjectTagline,
            entityID: subject.id,
            sourceText: trimmed
        ),
           let translated = ai.cachedTranslation(
            entityType: .subjectTagline,
            entityID: subject.id,
            sourceText: trimmed
           )?.trimmingCharacters(in: .whitespacesAndNewlines),
           !translated.isEmpty {
            return translated
        }
        return raw
    }
    public func tmdbAiringKind(for subjectID: String) -> TMDBAiring.Kind? {
        guard let subject = subject(id: subjectID) else { return nil }
        return episodeStillRecords[subjectID]?.airing?.kind(subjectEpisodeCount: subject.totalEpisodes)
    }
    /// Raw Chinese-first synopsis across Bangumi and TMDB (without AI translation overlay).
    /// Used as the canonical `sourceText` for AI translation pills, cache hashing, and TMDB enrichment.
    public func rawDisplaySynopsis(for subject: Subject) -> String {
        let record = episodeStillRecords[subject.id]
        let season = tmdbSeasonOverviewBySubject[subject.id] ?? record?.subjectOverview
        let show = tmdbShowOverviewBySubject[subject.id] ?? record?.showOverview
        return SynopsisText.preferred(
            bangumi: subject.synopsis,
            tmdb: tmdbSubjectOverview(for: subject.id),
            chineseSeason: season,
            showOverview: show
        )
    }
    /// Display synopsis (Chinese-first): Bangumi Chinese stays primary; when Bangumi
    /// is empty/「暂无简介」or non-Chinese (e.g. Japanese), prefers Chinese TMDB
    /// overview (season/movie first, then whole-show), and transparently surfaces
    /// any active cached AI Chinese translation across all browse/calendar/search/detail views.
    public func displaySynopsis(for subject: Subject) -> String {
        let raw = rawDisplaySynopsis(for: subject)
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed != "暂无简介",
              trimmed != "暂无介绍",
              AITranslationLanguageDetector.needsTranslation(trimmed) else {
            return raw
        }
        if ai.isShowingTranslatedMetadata(
            entityType: .subjectSynopsis,
            entityID: subject.id,
            sourceText: trimmed
        ),
           let translated = ai.cachedTranslation(
            entityType: .subjectSynopsis,
            entityID: subject.id,
            sourceText: trimmed
           )?.trimmingCharacters(in: .whitespacesAndNewlines),
           !translated.isEmpty {
            return translated
        }
        return raw
    }
    /// TMDB localized episode overview for a Bangumi episode id, if fetched.
    public func tmdbEpisodeOverview(subjectID: String, episodeID: Int) -> String? {
        guard episodeID > 0 else { return nil }
        if let value = tmdbEpisodeOverviewsBySubject[subjectID]?[episodeID], !value.isEmpty {
            return value
        }
        return episodeStillRecords[subjectID]?.episodeOverviews[episodeID]
    }
    /// TMDB localized episode title for a Bangumi episode id, if fetched.
    public func tmdbEpisodeTitle(subjectID: String, episodeID: Int) -> String? {
        guard episodeID > 0 else { return nil }
        if let value = tmdbEpisodeTitlesBySubject[subjectID]?[episodeID], !value.isEmpty {
            return value
        }
        return episodeStillRecords[subjectID]?.episodeTitles[episodeID]
    }
    /// Raw episode synopsis complementing Bangumi `desc` and TMDB `overview`
    /// without AI translation overlay.
    public func rawDisplayEpisodeSynopsis(for episode: Episode, subjectID: String? = nil) -> String {
        let resolvedSubjectID = subjectID ?? episode.subjectID
        let tmdb = episode.isProvisional
            ? nil
            : tmdbEpisodeOverview(subjectID: resolvedSubjectID, episodeID: episode.bgmEpisodeId)
        return SynopsisText.preferredEpisodeSynopsis(bangumi: episode.synopsis, tmdb: tmdb)
    }
    /// Raw episode title complementing Bangumi `name_cn`/`name` and TMDB `name`
    /// without AI translation overlay.
    public func rawDisplayEpisodeTitle(for episode: Episode, subjectID: String? = nil) -> String {
        let resolvedSubjectID = subjectID ?? episode.subjectID
        let tmdb = episode.isProvisional
            ? nil
            : tmdbEpisodeTitle(subjectID: resolvedSubjectID, episodeID: episode.bgmEpisodeId)
        return SynopsisText.preferredEpisodeTitle(bangumi: episode.title, tmdb: tmdb)
    }
    /// Display episode synopsis: complements Bangumi `desc` and TMDB `overview`,
    /// preferring whichever provides better Chinese plot text and transparently
    /// surfacing any active cached AI Chinese translation.
    public func displayEpisodeSynopsis(for episode: Episode, subjectID: String? = nil) -> String {
        let baseSynopsis = rawDisplayEpisodeSynopsis(for: episode, subjectID: subjectID)
        let trimmedSynopsis = baseSynopsis.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSynopsis.isEmpty else { return baseSynopsis }
        let baseTitle = rawDisplayEpisodeTitle(for: episode, subjectID: subjectID)
        let needsCheck = AITranslationLanguageDetector.needsTranslation(trimmedSynopsis)
            || AITranslationLanguageDetector.needsTranslation(
                baseTitle,
                shortTitleMode: true,
                allowSingleEnglishWord: true
            )
        guard needsCheck else { return baseSynopsis }
        return ai.displayedEpisodeSynopsis(
            episodeID: episode.id,
            originalTitle: baseTitle,
            originalSynopsis: baseSynopsis
        )
    }
    /// Display episode title: complements Bangumi `name_cn`/`name` and TMDB `name`,
    /// preferring real Chinese titles and transparently surfacing any active cached
    /// AI Chinese translation across detail, player, and queue surfaces.
    public func displayEpisodeTitle(for episode: Episode, subjectID: String? = nil) -> String {
        let baseTitle = rawDisplayEpisodeTitle(for: episode, subjectID: subjectID)
        let baseSynopsis = rawDisplayEpisodeSynopsis(for: episode, subjectID: subjectID)
        let needsCheck = AITranslationLanguageDetector.needsTranslation(
            baseTitle,
            shortTitleMode: true,
            allowSingleEnglishWord: true
        ) || (!baseSynopsis.isEmpty && AITranslationLanguageDetector.needsTranslation(baseSynopsis))
        guard needsCheck else { return baseTitle }
        return ai.displayedEpisodeTitle(
            episodeID: episode.id,
            originalTitle: baseTitle,
            originalSynopsis: baseSynopsis.isEmpty ? nil : baseSynopsis
        )
    }
    /// Publish overview into the observed map so preview/detail refresh without
    /// observing progressive still-image merges.
    public func publishTMDBOverview(from record: EpisodeStillRecord, subjectID: String) {
        if !record.episodeOverviews.isEmpty,
           tmdbEpisodeOverviewsBySubject[subjectID] != record.episodeOverviews {
            tmdbEpisodeOverviewsBySubject[subjectID] = record.episodeOverviews
        }
        if !record.episodeTitles.isEmpty,
           tmdbEpisodeTitlesBySubject[subjectID] != record.episodeTitles {
            tmdbEpisodeTitlesBySubject[subjectID] = record.episodeTitles
        }
        if let show = record.showOverview?
            .trimmingCharacters(in: .whitespacesAndNewlines), !show.isEmpty,
           tmdbShowOverviewBySubject[subjectID] != show {
            tmdbShowOverviewBySubject[subjectID] = show
        }
        if let season = record.subjectOverview?
            .trimmingCharacters(in: .whitespacesAndNewlines), !season.isEmpty,
           tmdbSeasonOverviewBySubject[subjectID] != season {
            tmdbSeasonOverviewBySubject[subjectID] = season
        }
        if let tagline = record.tagline?
            .trimmingCharacters(in: .whitespacesAndNewlines), !tagline.isEmpty {
            if tmdbTaglineBySubject[subjectID] != tagline {
                tmdbTaglineBySubject[subjectID] = tagline
            }
        } else if record.textVersion >= EpisodeStillRecord.textVersion {
            tmdbTaglineBySubject.removeValue(forKey: subjectID)
        }
        let overview = (record.subjectOverview ?? record.showOverview)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if (record.subjectOverview != nil || record.showOverview != nil || record.tagline != nil),
           record.language == TMDBLanguage.normalized(tmdbLanguage) {
            let existing = subjectEnrichments[subjectID]
            let enrichment = SubjectTMDBEnrichment(
                language: record.language,
                mapRef: record.mapRef,
                tmdbMediaType: existing?.tmdbMediaType,
                tmdbID: existing?.tmdbID,
                tmdbSeason: existing?.tmdbSeason,
                subjectOverview: record.subjectOverview,
                showOverview: record.showOverview,
                tagline: record.tagline,
                updatedAt: record.fetchedAt
            )
            subjectEnrichments[subjectID] = enrichment
            catalogDB.saveSubjectEnrichment(
                enrichment,
                for: subjectID,
                isPinned: pinnedCatalogSubjectIDs.contains(subjectID)
            )
        }
        guard !overview.isEmpty else { return }
        if tmdbOverviewBySubject[subjectID] != overview {
            tmdbOverviewBySubject[subjectID] = overview
        }
    }
    /// Display title: TMDB localized title for non-Chinese UIs when present.
    public func displayTitle(for subject: Subject) -> String {
        tmdbSubjectTitle(for: subject.id) ?? subject.title
    }
    public var danmakuPreferences: DanmakuPreferences {
        didSet {
            persistDanmakuPreferences()
            guard !isHydrating, !applyingRemotePreferences else { return }
            if oldValue.blockedKeywords != danmakuPreferences.blockedKeywords
                || oldValue.regexRules != danmakuPreferences.regexRules {
                reconcileBlocklistItemChanges()
            }
            if Self.danmakuLogicChanged(from: oldValue, to: danmakuPreferences) {
                markDanmakuLogicPreferenceDirty()
            }
        }
    }
    public var danmakuMappings: [String: DanmakuMapping] {
        didSet { persistDanmakuMappings() }
    }
    public var playbackPreferences = PlaybackPreferences() {
        didSet {
            persistPlaybackPreferences()
            if !isHydrating, !applyingRemotePreferences {
                markPlaybackBehaviorPreferenceDirty()
            }
        }
    }
    public var sourceSelectionPreferences = SourceSelectionPreferences() {
        didSet {
            persistSourceSelectionPreferences()
            if !isHydrating, !applyingRemotePreferences {
                markSourcePolicyPreferenceDirty()
            }
        }
    }
    public var subjectTrackPreferences: [String: SubjectTrackPreference] = [:] {
        didSet {
            persistSubjectTrackPreferences()
            if !isHydrating, !applyingRemotePreferences {
                reconcileSubjectTrackChanges(oldValue: oldValue, newValue: subjectTrackPreferences)
            }
        }
    }
    public var bangumiSyncPolicy = BangumiSyncPolicy() {
        didSet {
            guard !isHydrating else { return }
            if let data = try? JSONEncoder().encode(bangumiSyncPolicy) {
                defaults.set(data, forKey: "doki.sync.bangumi-policy.v1")
            }
            if !applyingRemotePreferences {
                markPlaybackBehaviorPreferenceDirty()
            }
        }
    }
    public var syncCategories = SyncCategoriesConfig() {
        didSet {
            guard !isHydrating else { return }
            if let data = try? JSONEncoder().encode(syncCategories) {
                defaults.set(data, forKey: "doki.sync.categories.v1")
            }
            handleSyncCategoriesChanged(from: oldValue, to: syncCategories)
        }
    }
    /// Triggers the one-time opt-in confirmation prompt when the user saves an AI API key
    /// while a SyncServer is already enabled and configured.
    public var pendingAIAPIKeySyncPrompt = false
    /// Set to `true` when SyncServer delivers remote `ai_api_key` records while this device
    /// still has `syncAIAPIKeys == false`, powering a 1-tap import banner in AI settings.
    public var hasRemoteAIAPIKeysAvailable = false
    /// Tracks non-secret remote AI API key slot names (e.g. `ai.key.profile-deepseek`) so the
    /// import banner automatically disappears if another device clears remote keys.
    @ObservationIgnored public var remoteAIAPIKeyAccounts: Set<String> = []
    /// One-shot pull-first flag used by `enableAIAPIKeySyncAndImport()` so stale local keys
    /// never overwrite fresher remote keys during an explicit import.
    @ObservationIgnored public var preferRemoteAIAPIKeysOnNextPull = false
    public var playbackDiagnostics: [PlaybackDiagnosticEvent] = []
    public var pureBlackDark: Bool = false {
        didSet { defaults.set(pureBlackDark, forKey: UpgradeKeys.pureBlackDark) }
    }
    public var visualEffectsLevel: DokiVisualEffectsLevel = .standard {
        didSet { defaults.set(visualEffectsLevel.rawValue, forKey: UpgradeKeys.visualEffectsLevel) }
    }
    public var loadingAnimationStyle: DokiLoadingAnimationStyle = .prism {
        didSet { defaults.set(loadingAnimationStyle.rawValue, forKey: UpgradeKeys.loadingAnimationStyle) }
    }
    public var libraryTrackingMode: Bool = false
    public var calendarExtendedDays: Bool = false
    public var customOnlineRules: [OnlineSourceRule] = []
    public var webRemoteServerRunning = false
    public var webRemoteURLString: String?
    @ObservationIgnored public var preResolvedNextRoute: (
        episodeID: String,
        route: PlaybackRoute,
        rule: OnlineSourceRule,
        sourceSubject: OnlineSourceSubject,
        sourceEpisode: OnlineSourceEpisode
    )?
    @ObservationIgnored public var preResolvedNextRouteAt: Date?
    @ObservationIgnored public var preResolvingEpisodeID: String?
    @ObservationIgnored public var preloadedPlaylistsCache: [URL: PreloadedHLSPlaylist] = [:]
    public var progressSyncConfig = ProgressSyncConfiguration()
    public var progressSyncState = ProgressSyncState()
    public var progressSyncInFlight = false
    public var progressSyncChecking = false
    public var progressSyncCheckMessage: String?
    public var progressSyncCheckWarning = false
    public var preferenceSyncState = PreferenceSyncState()
    public var preferenceSyncInFlight = false
    public var isSyncingAll = false
    public var lastUnifiedSyncAt: Date?
    public var unifiedSyncSummaryText: String?

    // MARK: Ephemeral UI state

    public var isRefreshing = false
    public var lastRefresh: Date?
    public var toast: ToastMessage?
    /// Debug launch helper: presenting a fullScreenCover from AppModel.init
    /// races scene setup, so the view presents it after the first appearance.
    @ObservationIgnored public var pendingDemoPlayer: (subjectID: String, episodeNumber: Int, startAt: Double?)?
    #if DEBUG
    @ObservationIgnored public var pendingSourceSelectionDemo: (subjectID: String?, manual: Bool)?
    #endif

    @ObservationIgnored public let environment: PlatformEnvironment
    @ObservationIgnored public let defaults: UserDefaults
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var progressPersistTask: Task<Void, Never>?
    @ObservationIgnored public var cachedCatalogClient: (key: String, client: CatalogClient)?
    @ObservationIgnored public var progressSyncClient = ProgressSyncClient()
    @ObservationIgnored public var preferenceSyncClient = PreferenceSyncClient()
    @ObservationIgnored public var progressSyncTask: Task<Void, Never>?
    @ObservationIgnored public var progressSyncRunTask: Task<Void, Never>?
    @ObservationIgnored public var preferenceSyncTask: Task<Void, Never>?
    @ObservationIgnored public var preferenceDebounceTask: Task<Void, Never>?
    @ObservationIgnored public var unifiedSyncTask: Task<Void, Never>?
    @ObservationIgnored public var unifiedServerSyncTask: Task<Void, Never>?
    @ObservationIgnored public var prePlaySyncTask: Task<Void, Never>?
    @ObservationIgnored public var pendingProgressSyncFollowUp = false
    @ObservationIgnored public var pendingPreferenceSyncFollowUp = false
    @ObservationIgnored public var lastPeriodicProgressPushAt: Date?
    @ObservationIgnored public var lastActivationProgressSyncAt: Date?
    @ObservationIgnored public var applyingRemotePreferences = false
    @ObservationIgnored public var lastKnownBlocklistKeys: Set<String> = []
    @ObservationIgnored var homeSyncStorageScope: String?
    @ObservationIgnored var homeSyncConfigurationRevision = 0
    @ObservationIgnored var deviceProgress: ProgressBook?
    @ObservationIgnored private var storedAICompanion: AICompanionModel?
    /// Live snapshot provider set by the active player screen (macOS/iOS) so the AI
    /// watch-along tool `get_player_scene_context` can read nearby subtitles & danmaku locally.
    @ObservationIgnored public var activePlayerSceneSnapshotProvider: (() -> AIPlayerSceneSnapshot?)?
    /// Optional test/override trace.moe client for `identify_anime_scene`.
    @ObservationIgnored public var traceMoeClientOverride: AITraceMoeClient?

    public var ai: AICompanionModel {
        if let storedAICompanion {
            storedAICompanion.reloadForCurrentScopeIfNeeded()
            return storedAICompanion
        }
        let created = AICompanionModel(
            defaults: defaults,
            credentialStore: environment.credentialStore,
            userDBProvider: { [weak self] in
                guard let self else {
                    return DokiUserDB(namespace: "device")
                }
                return self.userDB
            },
            scopeProvider: { [weak self] in
                self?.accountScope ?? "device"
            },
            toolExecutor: AppModelAIToolExecutor(model: self),
            unifiedTimelineEnabled: true
        )
        created.onSyncMutation = { [weak self] mutation in
            self?.handleAISyncMutation(mutation)
        }
        storedAICompanion = created
        return created
    }

    public var settingsAIValue: String {
        ai.settingsSummaryValue
    }

    func syncAICompanionScopeIfLoaded() {
        storedAICompanion?.reloadForCurrentScopeIfNeeded()
        restoreRemoteAIAPIKeysAvailableFlag()
    }

    // AppModel has ~180 stored properties whose initializer graph triggers a
    // Swift 6 SILCombine `visitBeginBorrowInst -> findPointerEscape` exponential
    // blowup under `-O` WMO; `init` runs once at launch so skipping SIL
    // optimization on `init` keeps full `-O` across the rest of DokiAppCore.
    @_optimize(none)
    public init(defaults: UserDefaults? = nil, environment: PlatformEnvironment? = nil) {
        let environment = environment ?? PlatformEnvironment.defaultFactory()
        self.environment = environment
        self.onlineSource = OnlineSourceClient(webKitResolver: environment.webKitResolver)
        // Fixture launches exercise destructive demo actions and preferences.
        // Keep them out of the user's normal catalog, Hub and progress store.
        #if DEBUG
        let fixtureLaunch = ProcessInfo.processInfo.arguments.contains("--demo-fixtures")
        let uiTestLaunch = ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1"
        if uiTestLaunch, let namespace = ProcessInfo.processInfo.environment["DOKI_TEST_CREDENTIAL_NAMESPACE"] {
            environment.credentialStore.testingNamespace = namespace
        }
        #else
        let fixtureLaunch = false
        let uiTestLaunch = false
        #endif
        let authFixtureLaunch = fixtureLaunch && ProcessInfo.processInfo.arguments.contains("--demo-auth-required")
        let testSuite = authFixtureLaunch ? "com.doki.tv.auth-ui-tests.v1"
            : (fixtureLaunch ? "com.doki.tv.fixtures.v1" : "com.doki.tv.ui-tests.v1")
        let defaults = defaults ?? ((fixtureLaunch || uiTestLaunch) ? UserDefaults(suiteName: testSuite)! : .standard)
        self.defaults = defaults
        self.bangumiGuestMode = defaults.bool(forKey: "doki.account.guest.v1")
        let launchArguments = ProcessInfo.processInfo.arguments
        let launchEnvironment = ProcessInfo.processInfo.environment
        let suppressBundledForTests = (fixtureLaunch || uiTestLaunch)
            && !launchArguments.contains("--demo-builtin-services")
            && launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] != "1"
        let effectiveBuiltIn = suppressBundledForTests ? .empty : environment.builtInConfig
        self.activeBuiltInConfig = effectiveBuiltIn
        TMDBImageRoute.configureBuiltInFallback(
            host: effectiveBuiltIn.tmdbRelayHost,
            accessKey: effectiveBuiltIn.tmdbRelayKey
        )
        func launchValue(_ name: String) -> String? {
            guard let index = launchArguments.firstIndex(of: name), index + 1 < launchArguments.count else {
                return nil
            }
            return launchArguments[index + 1]
        }
        let hasBangumiToken = environment.credentialStore.bangumiToken != nil
        let cachedAccountSnapshot: CachedBangumiAccount? = defaults.data(forKey: Keys.cachedAccount)
            .flatMap { try? JSONDecoder().decode(CachedBangumiAccount.self, from: $0) }
            .flatMap { $0.id > 0 ? $0 : nil }
        self.cachedAccount = cachedAccountSnapshot
        // Debug fixture/test account: no token, no network, but the same
        // per-account stores so relaunch and isolation tests are meaningful.
        #if DEBUG
        let fixtureAccountID = launchArguments.contains("--demo-account")
            ? 900001
            : defaults.object(forKey: "doki.fixture.account.v1") as? Int
        #else
        let fixtureAccountID: Int? = nil
        #endif
        if let fixtureAccountID { self.demoAccountID = fixtureAccountID }
        let startupAccountID = hasBangumiToken ? cachedAccountSnapshot?.id : fixtureAccountID
        let startupScope = startupAccountID.map { "direct:\($0)" }
        self.directAccountID = startupAccountID
        self.accountScope = startupScope
        self.manualWatchOverrides = [:]
        let routing = Self.makeStartupRouting(
            defaults: defaults,
            launchArguments: launchArguments,
            launchEnvironment: launchEnvironment,
            effectiveBuiltIn: effectiveBuiltIn,
            environment: environment
        )
        self.bangumiRouteMode = routing.mode
        self.bangumiCustomRoot = routing.customRoot
        self.bangumiRoutePolicy = routing.policy
        self.bangumiRouteLabel = routing.policy.preferredRoute.label
        self.directAccount = DirectBangumiClient(routePolicy: routing.policy)
        self.directLogin = DirectBangumiLogin(routePolicy: routing.policy, tokenName: environment.clientTokenName)
        usesFixtures = fixtureLaunch
        let library = DemoLibrary()
        self.library = library
        self.sources = DemoSources.all
        self.selectedCalendarDate = Calendar.current.startOfDay(for: .now)

        let decoded = Self.decodeInitialState(
            defaults: defaults,
            startupScope: startupScope,
            fixtureLaunch: fixtureLaunch,
            library: library
        )
        self.progress = decoded.progress
        self.danmakuPreferences = decoded.danmakuPreferences
        self.followOverrides = decoded.followOverrides
        self.followChangedAt = decoded.followChangedAt
        self.reminderOverrides = decoded.reminderOverrides
        self.manualWatchOverrides = decoded.manualWatchOverrides
        self.enabledSourceIDs = decoded.enabledSourceIDs
        self.selectedSourceID = decoded.selectedSourceID
        self.danmakuMappings = decoded.danmakuMappings

        let storedURL = defaults.string(forKey: Keys.hubURL) ?? ""
        self.hubURLString = "" // Standalone mode never restores a legacy Hub runtime dependency.
        self.hubState = storedURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (ProcessInfo.processInfo.arguments.contains("--demo-fixtures") ? .demo : .notConfigured)
            : .notChecked

        self.appearanceMode = AppearanceMode(
            rawValue: defaults.string(forKey: Keys.appearance) ?? ""
        ) ?? .system
        self.librarySort = LibrarySort(rawValue: defaults.string(forKey: "doki.library.sort.v1") ?? "") ?? .activity
        self.tmdbLanguageOverride = defaults.string(forKey: Keys.tmdbLanguage)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let testing = fixtureLaunch || uiTestLaunch || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        hydrateStartupState(
            startupScope: startupScope,
            fixtureLaunch: fixtureLaunch,
            testing: testing,
            hasBuiltInConfig: effectiveBuiltIn != .empty
        )
        #if DEBUG
        self.isHydrating = true
        defer { self.isHydrating = false }
        if uiTestLaunch, launchArguments.contains("--demo-auth-required") {
            configureAuthenticationFixture()
        }
        let arguments = ProcessInfo.processInfo.arguments
        if usesFixtures, arguments.contains("--demo-refresh-failure") {
            resourceFailures[refreshKey(.recommendations)] = 1
        }
        if arguments.contains("--demo-account"), fixtureLaunch {
            demoAccountID = 900001
            accountScope = "direct:900001"
            directAccountID = 900001
            cachedAccount = CachedBangumiAccount(id: 900001, username: "doki-demo", nickname: "演示账号", avatar: nil)
            accountStatus = HubAccountStatus(paired: true, bangumi: .init(id: 900001, username: "doki-demo", nickname: "演示账号", avatar: nil), binding: "direct:900001")
            accountSessionExpired = false
            progress = library.seededProgress()
            manualWatchOverrides = [:]
        }
        if arguments.contains("--demo-reset-progress") {
            progress = library.seededProgress()
        }
        if arguments.contains("--demo-clear-history") {
            progress = ProgressBook()
            manualWatchOverrides = [:]
        }
        // Deterministic layout fixtures for the rebuilt pages. They only touch
        // the in-memory demo library; no stored catalog or account data changes.
        if fixtureLaunch, arguments.contains("--demo-two-watching") {
            applyTwoWatchingFixture()
        }
        if fixtureLaunch, arguments.contains("--demo-large-library") {
            applyLargeLibraryFixture()
        }
        if fixtureLaunch, arguments.contains("--demo-empty-library") {
            self.library.subjects = []
            progress = ProgressBook()
            manualWatchOverrides = [:]
        }
        if fixtureLaunch, arguments.contains("--demo-guest-profile") {
            self.library.subjects = []
            manualWatchOverrides = [:]
        }
        if fixtureLaunch, arguments.contains("--demo-review-uncollected") {
            followOverrides.removeValue(forKey: "demo-subject-07")
            defaults.removeObject(forKey: "doki.collectionReview.v1.\(collectionReviewScope).demo-subject-07")
        }
        if fixtureLaunch, arguments.contains("--demo-calendar-times-failure") {
            // Keep the fixture schedule so posters and dates stay populated;
            // only the clock source reports a failure, like a real stale cache.
            calendarTimesError = "播放时刻更新失败，已保留上次结果"
        }
        if fixtureLaunch, arguments.contains("--demo-long-name") {
            let longName = "这是一个非常非常长的电视账号昵称用于验证操作不会被挤出屏幕而且它还要继续变长直到必须省略号为止继续追加一些文字"
            demoAccountID = 900001
            accountScope = "direct:900001"
            directAccountID = 900001
            cachedAccount = CachedBangumiAccount(id: 900001, username: "long-name-fixture", nickname: longName, avatar: nil)
            accountStatus = HubAccountStatus(paired: true, bangumi: .init(id: 900001, username: "long-name-fixture", nickname: longName, avatar: nil), binding: "direct:900001")
            accountSessionExpired = false
        }
        if arguments.contains("--demo-clean-catalog") {
            // Verifies a true first launch without deleting the user's saved
            // snapshot from disk.
            catalogSubjects = [:]
            catalogPicks = []
            discoveryShelves = []
            curatedDarkHorseIDs = []
            curatedCollectionItems = [:]
            curatedStudioItems = [:]
            curatedRankingItems = [:]
            curatedCreatorAvatars = [:]
            personalShelfPeekIDs = [:]
            discoveryCurationUpdatedAt = nil
            discoveryCurationStudiosAt = nil
            discoveryCurationCreatorsAt = nil
            discoveryCurationLoadedSource = nil
            discoveryCurationFailures = 0
            discoveryCurationRetryAfter = nil
            dailyArtworkProofs = [:]
            personalDiscoveryFingerprint = ""
            defaults.removeObject(forKey: "doki.discovery.snapshot.v1")
            catalogDays = [:]
            calendarAirings = [:]
            calendarBgmlistBeginDates = [:]
            calendarBgmlistEndDates = [:]
            calendarBgmlistItems = []
            calendarAniListSnapshot = nil
            calendarAniListIndexCache = nil
            calendarCompletionVerifiedAt = [:]
            for task in calendarCompletionTasks.values { task.cancel() }
            calendarCompletionTasks = [:]
            catalogPopular = []
            popularIsProvisional = false
            accountCollectionIDs = []
            accountCollectionTypes = [:]
            accountCollectionRates = [:]
            accountCollectionTags = [:]
            accountSubjectTags = [:]
            accountSubjectMetaTags = [:]
            accountCollectionUpdatedAt = [:]
            followChangedAt = [:]
            collectionStateChangedAt = [:]
            manualWatchChangedAt = [:]
            personalSeedHistory = []
            personalDisplayedSeedIDs = []
            personalRowSalt = 0
            personalSeedNeedsRotate = true
            accountCollectionHub = nil
        }
        // Fixture pages must be ready independently of lifecycle networking:
        // refreshResource deliberately skips all work in fixture mode.
        if hasDiscoveryFixtures { installDiscoveryFixtures() }
        if usesFixtures { installDiscoveryCurationFixtures() }
        if usesFixtures, arguments.contains("--demo-missing-collection-previews") {
            // Reproduces the 2026-11-24 report state for screenshots: only the
            // top featured collection has a prefetched card; every other card
            // must fall back to the designed placeholder (fixtures bypass the
            // lazy preview fill, so nothing refills them during the run).
            let keep = Set(DiscoveryCuration.featuredCollections(at: .now, limit: 1).map(\.id))
            curatedCollectionItems = curatedCollectionItems.filter { keep.contains($0.key) }
        }
        if arguments.contains("--demo-enable-danmaku") {
            danmakuPreferences.enabled = true
        }
        if let index = arguments.firstIndex(of: "--demo-hub-url"),
           index + 1 < arguments.count {
            hubURLString = arguments[index + 1]
            hubState = hubURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? .notConfigured : .notChecked
        }
        if arguments.contains("--demo-light") {
            appearanceMode = .light
        }
        if arguments.contains("--demo-dark") {
            appearanceMode = .dark
        }
        if let index = arguments.firstIndex(of: "--demo-search-query"), index + 1 < arguments.count { searchQuery = arguments[index + 1] }
        if let index = arguments.firstIndex(of: "--demo-search-scope"),
           index + 1 < arguments.count,
           let parsedScope = SearchScope(rawValue: arguments[index + 1]) {
            searchScope = parsedScope
        }
        if uiTestLaunch {
            if arguments.contains("--demo-search-history") {
                searchHistory = ["葬送的芙莉莲", "天气之子", "星海", "孤独摇滚！", "迷宫饭"]
            }
            if arguments.contains("--demo-search-error") {
                searchError = "网络连接超时，请检查网络连接后重试。"
            }
            if let index = arguments.firstIndex(of: "--demo-skip-op-seconds"),
               index + 1 < arguments.count,
               let seconds = Int(arguments[index + 1]) {
                playbackPreferences.opEdSkipSeconds = min(max(seconds, 0), 180)
            }
            if arguments.contains("--demo-skip-manual-only") {
                playbackPreferences.introSkipMode = .manualButton
                playbackPreferences.outroSkipMode = .manualButton
            }
            if let index = arguments.firstIndex(of: "--demo-danmaku-opacity"),
               index + 1 < arguments.count,
               let opacity = Double(arguments[index + 1]) {
                danmakuPreferences.opacity = min(max(opacity, 0.25), 1)
            }
        }
        // Shell / UITest cold-start helper: allow guest entry without the
        // onboarding gate. Restricted to DEBUG so Release never skips auth.
        if arguments.contains("--demo-skip-auth") {
            bangumiGuestMode = true
        }
        if let index = arguments.firstIndex(of: "--demo-tab"), index + 1 < arguments.count,
           let tab = AppTab(rawValue: arguments[index + 1]) {
            selectedTab = tab
        }
        if let index = arguments.firstIndex(of: "--demo-catalog-preview"), index + 1 < arguments.count,
           let cardIndex = Int(arguments[index + 1]) {
            // Deterministic preview screenshot route; the page still fills its
            // stage from real (fixture or live) entries.
            selectedTab = .catalog
            pendingCatalogPreviewIndex = cardIndex
        }
        if let index = arguments.firstIndex(of: "--demo-route"), index + 1 < arguments.count {
            let route = arguments[index + 1]
            selectedTab = .settings
            switch route {
            case "source": settingsPath = [.sourceSettings]
            case "danmaku": settingsPath = [.danmakuSettings]
            case "auth": settingsPath = [.bangumiAuth]
            case "auth-email": settingsPath = [.bangumiAuth, .bangumiEmailLogin]
            case "auth-token": settingsPath = [.bangumiAuth, .bangumiTokenLogin]
            case "history": settingsPath = [.playbackHistory]
            case "history-manage": settingsPath = [.playbackHistory, .playbackHistoryManage]
            case "storage": settingsPath = [.storageSettings]
            case "integration": settingsPath = [.integrationSettings]
            case "progress-sync": settingsPath = [.integrationSettings, .progressSyncSettings]
            case "tmdb-token": settingsPath = [.integrationSettings, .tmdbTokenEditor]
            case "danmaku-credentials": settingsPath = [.integrationSettings, .danmakuCredentialEditor]
            case "player":
                selectedTab = .discover
                let id = arguments.firstIndex(of: "--demo-subject").flatMap { index in
                    index + 1 < arguments.count ? arguments[index + 1] : nil
                } ?? "demo-subject-01"
                let episodeNumber = arguments.firstIndex(of: "--demo-episode").flatMap { index in
                    index + 1 < arguments.count ? Int(arguments[index + 1]) : nil
                } ?? 5
                let startAt = arguments.firstIndex(of: "--demo-start-at").flatMap { index in
                    index + 1 < arguments.count ? Double(arguments[index + 1]) : nil
                }
                pendingDemoPlayer = (id, episodeNumber, startAt)
            case "about": settingsPath = [.about]
            case "licenses": settingsPath = [.licenses]
            case "notifications": settingsPath = [.notificationSettings]
            case "diagnostics": settingsPath = [.diagnostics]
            case "appearance": settingsPath = [.appearanceSettings]
            case "source-select":
                selectedTab = .discover
                let subjectID = arguments.firstIndex(of: "--demo-subject").flatMap { index in
                    index + 1 < arguments.count ? arguments[index + 1] : nil
                }
                pendingSourceSelectionDemo = (subjectID, arguments.contains("--manual"))
            case "detail":
                selectedTab = .discover
                let id = arguments.firstIndex(of: "--demo-subject").flatMap { index in
                    index + 1 < arguments.count ? arguments[index + 1] : nil
                } ?? "demo-subject-02"
                discoverPath = [.subject(id)]
            default:
                break
            }
        }
        // Fixture source pages use the bundled maintenance catalog (no
        // network) so the list, detail and observation rows are inspectable.
        if arguments.contains("--demo-source-catalog") {
            installMaintainedSources(includeFixtures: true)
        }
        if arguments.contains("--demo-maintenance-settings") {
            selectedTab = .settings
            settingsPath = [.sourceSettings, .sourceSubscription]
        }
        if arguments.contains("--demo-source-detail") {
            selectedTab = .settings
            let ruleID = arguments.firstIndex(of: "--demo-source-detail").flatMap { index in
                index + 1 < arguments.count ? arguments[index + 1] : nil
            }
            if let ruleID, onlineRules.contains(where: { $0.id == ruleID }) {
                settingsPath = [.sourceSettings, .sourceDetail(ruleID)]
            } else if let first = onlineRules.first {
                settingsPath = [.sourceSettings, .sourceDetail(first.id)]
            }
        }
        // In-memory service credentials + stubbed transports for the service
        // pages. Nothing is written to the Keychain; DOKI_UI_TESTING also points
        // the credential store at a test namespace.
        if arguments.contains("--demo-service-credentials") || arguments.contains("--demo-builtin-services") {
            let isBuiltInDemo = arguments.contains("--demo-builtin-services")
            if !isBuiltInDemo {
                serviceCredentials = TVServiceCredentials(
                    tmdb: "fixture-tmdb-token",
                    dandanID: "fixture-app-id",
                    dandanSecret: "fixture-app-secret"
                )
            }
            let scenario = launchEnvironment["DOKI_SERVICE_CHECK_SCENARIO"] ?? "pass"
            let transport = DirectHTTP { request, _ in
                let url = request.url!
                switch scenario {
                case "auth":
                    return .init(data: Data(), status: 401, url: url)
                case "quota":
                    return .init(data: Data(), status: 429, url: url)
                case "network":
                    throw URLError(.notConnectedToInternet)
                case "empty":
                    return .init(data: Data(#"{"animes":[]}"#.utf8), status: 200, url: url)
                case "slow":
                    try await Task.sleep(for: .seconds(20))
                    return .init(data: Data(), status: 200, url: url)
                default:
                    if url.path.hasPrefix("/3/") {
                        return .init(data: Data(#"{"images":{}}"#.utf8), status: 200, url: url)
                    }
                    return .init(
                        data: Data(#"{"animes":[{"animeTitle":"葬送的芙莉莲","episodes":[]}]}"#.utf8),
                        status: 200,
                        url: url
                    )
                }
            }
            if isBuiltInDemo {
                directTMDB = DirectTMDBClient(
                    token: "",
                    apiHost: activeBuiltInConfig.tmdbRelayHost,
                    relayKey: activeBuiltInConfig.tmdbRelayKey,
                    http: transport
                )
                directDanmaku = DirectDanmakuClient(
                    relayHost: activeBuiltInConfig.danmakuRelayHost,
                    relayKey: activeBuiltInConfig.danmakuRelayKey,
                    http: transport
                )
            } else {
                directTMDB = DirectTMDBClient(token: serviceCredentials.tmdb, http: transport)
                directDanmaku = DirectDanmakuClient(
                    appID: serviceCredentials.dandanID,
                    secret: serviceCredentials.dandanSecret,
                    http: transport
                )
            }
            // Demo services answer TMDB with canned payloads, so company search
            // is disabled here; the real wiring lives in rebuildDirectTMDB().
            studioLogoResolver = nil
            serviceConfigurationRevision += 1
        }
        if arguments.contains("--demo-source-panel-data") {
            let json = #"{"factoryId":"web-selector","version":2,"arguments":{"name":"测试片源（自造）","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}"#
            if let rule = try? JSONDecoder().decode(OnlineSourceRule.self, from: Data(json.utf8)) {
                onlineRules = [rule]
                onlineSource = OnlineSourceClient(http: DirectHTTP { request, _ in
                    let path = request.url?.path ?? ""
                    let delay: Double = (path.hasPrefix("/chs/") || path.hasPrefix("/cht/")) ? 4.5 : 1.0
                    try await Task.sleep(for: .seconds(delay))
                    let text = path == "/search"
                        ? "<a href='/other'>同名作品 · 第二季（自造）</a><a href='/show'>星海邮差（自造）</a>"
                        : "<a href='/play/1'>第1话</a><a href='/play/5'>第5话</a><a href='/play/6'>第6话</a>"
                    return .init(data: Data(text.utf8), status: 200, url: request.url!)
                })
            }
        }
        #endif
        // The first outlined-danmaku default was too heavy and made dense
        // comments look noisy. Reset that one default once after every stored
        // property exists; an explicit non-default choice is preserved.
        if defaults.object(forKey: "doki.danmaku.stroke-reset.v1") == nil {
            if abs(danmakuPreferences.strokeWidth - 2.0) < 0.001 {
                danmakuPreferences.strokeWidth = 0
            }
            defaults.set(true, forKey: "doki.danmaku.stroke-reset.v1")
        }
        // Remove legacy journals and watched marks once so subsequent launches
        // do not copy the entire UserDefaults plist via dictionaryRepresentation().
        if !fixtureLaunch, defaults.object(forKey: "doki.legacy-history-cleanup.v1") == nil {
            for key in defaults.dictionaryRepresentation().keys {
                let isHistory = key == Keys.progress
                    || key.hasPrefix("doki.progressScope.")
                    || (key.hasPrefix("doki.history.v2.") && key != Self.deviceHistoryKey)
                let isWatch = key == Keys.watchOverrides || key.hasPrefix("doki.watchScope.")
                if isHistory || isWatch { defaults.removeObject(forKey: key) }
            }
            defaults.set(true, forKey: "doki.legacy-history-cleanup.v1")
        }
        persistProgress()
        persistDanmakuMappings()
    }

    // MARK: Derived content

    public var todayAvailable: [AiringEntry] {
        if usesFixtures {
            return library.todayEntries.filter { $0.availability == .available }
        }
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: .now)
        return calendarSortedSubjects(on: .now, calendar: calendar).map { subject in
            let display = calendarAiringDisplay(for: subject, on: .now, calendar: calendar)
            let airDate: Date
            if let mins = display?.sortMinutes, mins >= 0, mins < 24 * 60 {
                airDate = calendar.date(byAdding: .minute, value: mins, to: todayStart) ?? todayStart
            } else {
                airDate = todayStart
            }
            let ep = nextEpisode(for: subject)
                ?? episodes(for: subject).last
                ?? Episode(
                    id: "today-\(subject.id)",
                    bgmEpisodeId: 0,
                    subjectID: subject.id,
                    number: max(1, subject.totalEpisodes ?? 1),
                    sort: Double(max(1, subject.totalEpisodes ?? 1)),
                    title: display?.shortLabel ?? "今日放送",
                    synopsis: "",
                    durationSeconds: 1440,
                    airDate: airDate,
                    availability: .available
                )
            return AiringEntry(subject: subject, episode: ep, airDate: airDate, availability: .available)
        }
    }

    public var todayScheduled: [AiringEntry] {
        usesFixtures ? library.todayEntries.filter { $0.availability == .scheduled } : []
    }

    public var seasonPicks: [Subject] {
        if usesFixtures {
            #if DEBUG
            // Multi-row focus regressions need the same shelf density as the
            // live catalog; the normal fixture set contains only five picks.
            if ProcessInfo.processInfo.arguments.contains("--demo-dense-shelves") { return library.subjects }
            #endif
            return library.seasonPicks
        }
        return catalogPicks.compactMap { catalogSubjects[$0] }
    }

    public var watchingCount: Int {
        allFollowedSubjects.filter { $0.followState == .watching }.count
    }

    public var completedCount: Int {
        allFollowedSubjects.filter { $0.followState == .completed }.count
    }

    public var calendarEntries: [AiringEntry] {
        usesFixtures ? library.airingEntries(on: selectedCalendarDate) : []
    }

    public var calendarAvailable: [AiringEntry] {
        calendarEntries.filter { $0.availability == .available }
    }

    public var calendarScheduled: [AiringEntry] {
        calendarEntries.filter { $0.availability != .available }
    }

    public var searchResults: [Subject] {
        if usesFixtures {
            return searchError == nil ? library.search(searchQuery) : []
        }
        return completedSearchQuery == searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            ? rankedSearchResults
            : []
    }

    /// The header shows every known local/seed addition as well as the upstream
    /// total. `searchTotal` itself stays the Bangumi pagination total.
    public var searchDisplayTotal: Int {
        if usesFixtures { return searchResults.count }
        let loadedRemoteIDs = Set(remoteSearchResults.map(\.id))
        let extras = searchExtraSubjectIDs.subtracting(loadedRemoteIDs).count
        return max(searchTotal, remoteSearchResults.count) + extras
    }

    public var suggestedSubjects: [Subject] {
        usesFixtures ? library.seasonPicks : catalogPicks.compactMap { catalogSubjects[$0] }
    }

    public var selectedSource: SourceProvider? {
        sources.first { $0.id == selectedSourceID }
    }

    public var enabledSources: [SourceProvider] {
        sources.filter { enabledSourceIDs.contains($0.id) }
    }

    public var appVersion: String {
        "\(environment.resources.shortVersion) (\(environment.resources.buildVersion))"
    }

    public var demoMediaURL: URL? {
        environment.resources.url(forResource: "doki-demo-24min", withExtension: "mp4")
            ?? environment.resources.url(
                forResource: "doki-demo-24min",
                withExtension: "mp4",
                subdirectory: "DemoMedia"
            )
    }

    private func scheduleSourceHealthPersist() {
        sourceHealthPersistTask?.cancel()
        sourceHealthPersistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled, let self else { return }
            self.writeSourceHealth()
        }
    }

    /// Flush the debounced health snapshot before the app goes to background or
    /// the player closes, so a termination cannot drop the last observations.
    public func flushSourceHealth() {
        sourceHealthPersistTask?.cancel()
        sourceHealthPersistTask = nil
        writeSourceHealth()
    }

    private func writeSourceHealth() {
        if let data = try? JSONEncoder().encode(sourceHealth) {
            defaults.set(data, forKey: "doki.source-health.v2")
        }
    }

    public func showToast(_ message: String) {
        toastTask?.cancel()
        let toast = ToastMessage(message: message)
        self.toast = toast
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.8))
            guard !Task.isCancelled, self?.toast?.id == toast.id else { return }
            self?.toast = nil
        }
    }

    public func selectCalendarDay(_ date: Date) {
        selectedCalendarDate = Calendar.current.startOfDay(for: date)
    }

    public func dismissPlayer() {
        playerRoute = nil
        flushPendingWrites()
    }

    // MARK: Persistence

    public func applyFollowOverrides() {
        for (id, state) in followOverrides {
            guard let index = library.subjects.firstIndex(where: { $0.id == id }) else { continue }
            library.subjects[index].followState = state
        }
        for id in catalogSubjects.keys where catalogSubjects[id]?.isRealCatalog == true {
            catalogSubjects[id]?.followState = resolvedFollowState(for: id)
        }
        for index in remoteSearchResults.indices where remoteSearchResults[index].isRealCatalog {
            remoteSearchResults[index].followState = resolvedFollowState(for: remoteSearchResults[index].id)
        }
        for index in rankedSearchResults.indices where rankedSearchResults[index].isRealCatalog {
            rankedSearchResults[index].followState = resolvedFollowState(for: rankedSearchResults[index].id)
        }
        storedCatalogBrowser?.syncAccountFollowStates()
    }

    #if DEBUG
    /// Layout fixture: keep exactly two works in 在看 so the poster wall can be
    /// checked with a short row (no stretching, no invented filler card).
    public func applyTwoWatchingFixture() {
        var seenWatching = 0
        for index in library.subjects.indices where library.subjects[index].followState == .watching {
            seenWatching += 1
            if seenWatching > 2 { library.subjects[index].followState = .planned }
        }
    }

    /// Layout fixture: 122 works with 0/2/13/97/7/3 category counts, so the
    /// measured category widths are checked with three-digit numbers and a
    /// multi-row wall. Paused and dropped are separate categories. Every poster
    /// still comes from the demo artwork set, so this proves layout only, never
    /// catalogue or account data.
    public func applyLargeLibraryFixture() {
        let base = library.subjects
        guard !base.isEmpty else { return }
        var clones: [Subject] = []
        for index in 0..<122 {
            let seed = base[index % base.count]
            let follow: Subject.FollowState
            if index < 2 { follow = .watching }
            else if index < 15 { follow = .planned }
            else if index < 112 { follow = .completed }
            else if index < 119 { follow = .paused }
            else { follow = .dropped }
            let title: String
            if index == 2 {
                title = "雨停之前，请把这封没有寄出的信读给远方的你 第二季"
            } else if index == 3 {
                title = "小宇宙厨房 特别篇 冬季限定"
            } else {
                title = "\(seed.title) \(index + 1)"
            }
            clones.append(Subject(
                id: "demo-large-\(index)",
                bgmSubjectId: 950_000 + index,
                title: title,
                originalTitle: seed.originalTitle,
                tagline: seed.tagline,
                synopsis: seed.synopsis,
                year: seed.year,
                season: seed.season,
                genres: seed.genres,
                posterAsset: seed.posterAsset,
                backdropAsset: seed.backdropAsset,
                accentHex: seed.accentHex,
                rating: seed.rating,
                totalEpisodes: seed.totalEpisodes,
                weekday: seed.weekday,
                broadcastTime: seed.broadcastTime,
                followState: follow,
                updateState: seed.updateState,
                isSeasonPick: seed.isSeasonPick
            ))
        }
        library.subjects = clones
    }
    #endif

    @ObservationIgnored private let defaultsPersistQueue = DispatchQueue(label: "Doki.defaults-persist", qos: .utility)

    private final class SendableDefaultsBox: @unchecked Sendable {
        let defaults: UserDefaults
        init(_ defaults: UserDefaults) { self.defaults = defaults }
    }

    private final class AtomicGeneration: @unchecked Sendable {
        private let lock = NSLock()
        private var value: UInt64 = 0
        func next() -> UInt64 { lock.withLock { value &+= 1; return value } }
        func current() -> UInt64 { lock.withLock { value } }
    }

    @ObservationIgnored private let progressPersistGen = AtomicGeneration()

    private func scheduleProgressPersist() {
        progressPersistTask?.cancel()
        progressPersistTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, let self else { return }
            self.persistProgressAsync()
        }
    }

    private func persistProgressAsync() {
        var snapshot = progress
        snapshot.prune(limit: 2000)
        let dbScope = homeSyncStorageScope ?? "device"
        if !usesFixtures {
            userDB.saveProgressBook(snapshot, scope: dbScope)
        }
        let primaryKey = homeSyncStorageScope.map { "doki.account.progress.v1." + $0 } ?? Self.deviceHistoryKey
        var deviceSnapshot = homeSyncStorageScope != nil ? deviceProgress : nil
        deviceSnapshot?.prune(limit: 2000)
        if let deviceSnapshot, !usesFixtures {
            userDB.saveProgressBook(deviceSnapshot, scope: "device")
        }
        let defaultsBox = SendableDefaultsBox(defaults)
        let genBox = progressPersistGen
        let token = genBox.next()
        defaultsPersistQueue.async {
            guard genBox.current() == token else { return }
            var defaultsSnapshot = snapshot
            defaultsSnapshot.prune(limit: 300)
            if let data = try? JSONEncoder().encode(defaultsSnapshot) {
                guard genBox.current() == token else { return }
                defaultsBox.defaults.set(data, forKey: primaryKey)
            }
            if var deviceSnapshot {
                deviceSnapshot.prune(limit: 300)
                if let data = try? JSONEncoder().encode(deviceSnapshot) {
                    guard genBox.current() == token else { return }
                    defaultsBox.defaults.set(data, forKey: Self.deviceHistoryKey)
                }
            }
        }
    }

    /// Non-blocking single-row SQLite upsert + debounced UserDefaults mirror used
    /// on hot playback events (pause, seek, auto-skip, watched threshold) so
    /// `@MainActor` never stalls behind `userDB.flush()` or a 2,000-row rewrite.
    func persistPlaybackEntryAsync(_ entry: PlaybackPosition?, scope: String, mirrorToDevice: Bool) {
        if let entry, !usesFixtures {
            userDB.upsertProgress(entry, scope: scope)
            if mirrorToDevice && scope != "device" {
                userDB.upsertProgress(entry, scope: "device")
            }
        }
        persistProgressSyncState()
        scheduleProgressPersist()
    }

    /// Flush the debounced journal before backgrounding, closing the player or
    /// terminating the scene. Uses generation gating instead of `queue.sync` so
    /// `@MainActor` never blocks behind `.utility` background encoding.
    public func flushPendingWrites() {
        flushPendingWritesWithoutSync()
        if progressSyncPendingCount > 0 || preferenceSyncPendingCount > 0 || !syncQueue.pendingItems(for: activeAccountScope ?? "").isEmpty {
            flushForBackgroundTransition()
        }
    }

    public func flushPendingWritesWithoutSync() {
        progressPersistTask?.cancel()
        progressPersistTask = nil
        _ = progressPersistGen.next()
        persistProgress()
        persistProgressSyncState()
        persistPreferenceSyncState()
        if !usesFixtures { userDB.flush() }
    }

    private func persistProgress() {
        // Local-first account-scoped SQLite WAL journal (up to 2,000 entries),
        // completely decoupled from the SyncServer URL.
        var snapshot = progress
        snapshot.prune(limit: 2000)
        let dbScope = homeSyncStorageScope ?? "device"
        if !usesFixtures {
            userDB.saveProgressBook(snapshot, scope: dbScope)
        }
        var defaultsSnapshot = snapshot
        defaultsSnapshot.prune(limit: 300)
        if let data = try? JSONEncoder().encode(defaultsSnapshot) {
            defaults.set(data, forKey: homeSyncStorageScope.map { "doki.account.progress.v1." + $0 } ?? Self.deviceHistoryKey)
        }
        if var deviceProgress, homeSyncStorageScope != nil {
            deviceProgress.prune(limit: 2000)
            if !usesFixtures {
                userDB.saveProgressBook(deviceProgress, scope: "device")
            }
            deviceProgress.prune(limit: 300)
            if let data = try? JSONEncoder().encode(deviceProgress) {
                defaults.set(data, forKey: Self.deviceHistoryKey)
            }
        }
    }

    public static let deviceHistoryKey = "doki.history.v2.device"
    public static let deviceWatchKey = "doki.watch.v2.device"

    private func persistFollowOverrides() {
        let key = accountScope.map { "doki.followScope.v2." + $0 } ?? Keys.followOverrides
        if let data = try? JSONEncoder().encode(followOverrides) {
            defaults.set(data, forKey: key)
        }
    }

    private func persistFollowChangedAt() {
        let key = accountScope.map { "doki.followChangedAt.v1." + $0 } ?? "doki.followChangedAt.v1"
        if let data = try? JSONEncoder().encode(followChangedAt) {
            defaults.set(data, forKey: key)
        }
    }

    private struct StartupRouting {
        let mode: BangumiRouteMode
        let customRoot: String
        let policy: BangumiRoutePolicy
    }

    private struct InitialDecodedState {
        let progress: ProgressBook
        let danmakuPreferences: DanmakuPreferences
        let followOverrides: [String: Subject.FollowState]
        let followChangedAt: [String: Date]
        let reminderOverrides: [String: Bool]
        let manualWatchOverrides: [String: Bool]
        let enabledSourceIDs: Set<String>
        let selectedSourceID: String
        let danmakuMappings: [String: DanmakuMapping]
    }

    @inline(never)
    private static func makeStartupRouting(
        defaults: UserDefaults,
        launchArguments: [String],
        launchEnvironment: [String: String],
        effectiveBuiltIn: DokiBuiltInConfig,
        environment: PlatformEnvironment
    ) -> StartupRouting {
        func launchValue(_ name: String) -> String? {
            guard let index = launchArguments.firstIndex(of: name), index + 1 < launchArguments.count else {
                return nil
            }
            return launchArguments[index + 1]
        }
        let storedModeRaw = defaults.string(forKey: Keys.bangumiRouteMode) ?? ""
        let storedMode = storedModeRaw.isEmpty ? nil : BangumiRouteMode.fromStoredRawValue(storedModeRaw)
        let storedMirrorRaw = defaults.string(forKey: Keys.bangumiCustomRoot) ?? ""
        let normalizedStoredMirror = BangumiRoute.normalizedRoot(storedMirrorRaw)
        let isLegacyBuiltInMirror = effectiveBuiltIn.bangumiCustomRoot != nil
            && normalizedStoredMirror == effectiveBuiltIn.bangumiCustomRoot
        let migratedUserCustomRoot: String
        let migratedDefaultMode: BangumiRouteMode
        if isLegacyBuiltInMirror {
            migratedUserCustomRoot = ""
            defaults.removeObject(forKey: Keys.bangumiCustomRoot)
            migratedDefaultMode = storedMode ?? .cloud
        } else {
            migratedUserCustomRoot = storedMirrorRaw
            migratedDefaultMode = storedMode ?? .cloud
        }
        if !storedModeRaw.isEmpty && storedModeRaw != migratedDefaultMode.rawValue {
            defaults.set(migratedDefaultMode.rawValue, forKey: Keys.bangumiRouteMode)
        }
        let routeMode = (launchEnvironment["DOKI_BANGUMI_ROUTE"] ?? launchValue("--bangumi-route"))
            .flatMap(BangumiRouteMode.fromStoredRawValue) ?? migratedDefaultMode
        let customRoot = launchEnvironment["DOKI_BANGUMI_MIRROR"] ?? launchValue("--bangumi-mirror") ?? migratedUserCustomRoot
        let resolvedCustomRoot = BangumiRoute.normalizedRoot(customRoot) ?? effectiveBuiltIn.bangumiCustomRoot
        let usesBuiltInRoot = BangumiRoute.normalizedRoot(customRoot) == nil && effectiveBuiltIn.bangumiCustomRoot != nil
        #if DEBUG
        let simulateBangumiDown = launchEnvironment["DOKI_SIMULATE_BANGUMI_DOWN"] == "1"
            || launchArguments.contains("--debug-simulate-bangumi-down")
        let bangumiTransport: any BangumiTransport = simulateBangumiDown
            ? DebugUnavailableBangumiTransport()
            : environment.transportFactory.makeTransport()
        #else
        let bangumiTransport: any BangumiTransport = environment.transportFactory.makeTransport()
        #endif
        let routePolicy = BangumiRoutePolicy(
            configuration: BangumiRouteConfiguration(
                mode: routeMode,
                customRoot: resolvedCustomRoot,
                isBuiltInCustomRoot: usesBuiltInRoot
            ),
            transport: bangumiTransport
        )
        environment.artworkCache.installRouting(policy: routePolicy)
        return StartupRouting(mode: routeMode, customRoot: customRoot, policy: routePolicy)
    }

    @inline(never)
    private static func decodeInitialState(
        defaults: UserDefaults,
        startupScope: String?,
        fixtureLaunch: Bool,
        library: DemoLibrary
    ) -> InitialDecodedState {
        let decoder = JSONDecoder()
        let progress: ProgressBook
        if fixtureLaunch {
            progress = library.seededProgress()
        } else if let data = defaults.data(forKey: Self.deviceHistoryKey),
                  let stored = try? decoder.decode(ProgressBook.self, from: data) {
            progress = stored
        } else {
            var migrated = ProgressBook()
            for (key, value) in defaults.dictionaryRepresentation() {
                let isHistory = key == Keys.progress
                    || key.hasPrefix("doki.progressScope.")
                    || (key.hasPrefix("doki.history.v2.") && key != Self.deviceHistoryKey)
                guard isHistory, let data = value as? Data,
                      let book = try? decoder.decode(ProgressBook.self, from: data) else { continue }
                migrated.merge(book)
            }
            progress = migrated
        }

        let danmakuPreferences: DanmakuPreferences
        if fixtureLaunch {
            danmakuPreferences = DanmakuPreferences()
        } else if let data = defaults.data(forKey: Keys.danmakuPreferences),
                  let stored = try? decoder.decode(DanmakuPreferences.self, from: data) {
            var loaded = stored.normalized()
            if !defaults.bool(forKey: Keys.danmakuPreferencesMigratedV2) {
                defaults.set(true, forKey: Keys.danmakuPreferencesMigratedV2)
                if loaded.area == .topThird && loaded.deduplicateBurst && !loaded.allowOverlap {
                    loaded.area = .half
                    loaded.deduplicateBurst = false
                    loaded.lineSpacing = .standard
                    loaded.avoidsSubtitleArea = true
                    if let updated = try? JSONEncoder().encode(loaded) {
                        defaults.set(updated, forKey: Keys.danmakuPreferences)
                    }
                }
            }
            danmakuPreferences = loaded
        } else {
            defaults.set(true, forKey: Keys.danmakuPreferencesMigratedV2)
            danmakuPreferences = DanmakuPreferences()
        }

        let followKey = startupScope.map { "doki.followScope.v2." + $0 } ?? Keys.followOverrides
        let followOverrides: [String: Subject.FollowState]
        if let data = defaults.data(forKey: followKey),
           let stored = try? decoder.decode([String: Subject.FollowState].self, from: data) {
            followOverrides = stored
        } else if startupScope == nil, let data = defaults.data(forKey: Keys.followOverrides),
                  let stored = try? decoder.decode([String: Subject.FollowState].self, from: data) {
            followOverrides = stored
        } else {
            followOverrides = [:]
        }
        let followChangedKey = startupScope.map { "doki.followChangedAt.v1." + $0 } ?? "doki.followChangedAt.v1"
        let followChangedAt = defaults.data(forKey: followChangedKey)
            .flatMap { try? decoder.decode([String: Date].self, from: $0) } ?? [:]
        let reminderOverrides = defaults.data(forKey: Keys.reminderOverrides)
            .flatMap { try? decoder.decode([String: Bool].self, from: $0) } ?? [:]
        let manualWatchOverrides: [String: Bool]
        if let scope = startupScope {
            manualWatchOverrides = defaults.dictionary(forKey: "doki.watch.account." + scope) as? [String: Bool] ?? [:]
        } else if let stored = defaults.dictionary(forKey: Self.deviceWatchKey) as? [String: Bool] {
            manualWatchOverrides = stored
        } else {
            var migrated: [String: Bool] = [:]
            for (key, value) in defaults.dictionaryRepresentation()
            where key == Keys.watchOverrides || key.hasPrefix("doki.watchScope.") {
                if let map = value as? [String: Bool] { migrated.merge(map) { _, new in new } }
            }
            manualWatchOverrides = migrated
        }

        let enabled = Set(defaults.stringArray(forKey: Keys.enabledSources)
            ?? DemoSources.all.filter { $0.status != .disabled }.map(\.id))
        let storedSource = defaults.string(forKey: Keys.selectedSource)
        let validSources = DemoSources.all.filter { $0.status != .disabled && enabled.contains($0.id) }
        let selectedSourceID = (storedSource.flatMap { s in validSources.contains { $0.id == s } ? s : nil })
            ?? validSources.first?.id ?? ""

        let danmakuMappings: [String: DanmakuMapping]
        if fixtureLaunch {
            let episodeID = "demo-subject-01-ep-05"
            danmakuMappings = [
                episodeID: DanmakuMapping(
                    episodeID: episodeID,
                    danmakuEpisodeID: "923450000000000105",
                    title: "星海邮差 · 第 5 话",
                    revision: 1,
                    confirmed: true,
                    provenance: "自造 fixture · 已确认（演示）"
                )
            ]
        } else if let data = defaults.data(forKey: Keys.danmakuMappings),
                  let stored = try? decoder.decode([String: DanmakuMapping].self, from: data) {
            danmakuMappings = stored
        } else {
            danmakuMappings = [:]
        }

        return InitialDecodedState(
            progress: progress,
            danmakuPreferences: danmakuPreferences,
            followOverrides: followOverrides,
            followChangedAt: followChangedAt,
            reminderOverrides: reminderOverrides,
            manualWatchOverrides: manualWatchOverrides,
            enabledSourceIDs: enabled,
            selectedSourceID: selectedSourceID,
            danmakuMappings: danmakuMappings
        )
    }

    /// Kept `@inline(never)` outside `AppModel.init` so Swift 6 `-O` SILCombine
    /// does not hit quadratic `visitBeginBorrowInst` blowup on the giant initializer.
    @inline(never)
    private func hydrateStartupState(
        startupScope: String?,
        fixtureLaunch: Bool,
        testing: Bool,
        hasBuiltInConfig: Bool
    ) {
        let wasHydrating = isHydrating
        isHydrating = true
        defer { isHydrating = wasHydrating }
        let decoder = JSONDecoder()
        if let scope = startupScope {
            remoteEpisodeStates = defaults.data(forKey: "doki.remoteEpisodes.v2." + scope)
                .flatMap { try? decoder.decode([String: Bool].self, from: $0) } ?? [:]
            remoteEpisodeStatesFetchedAt = defaults.data(forKey: "doki.remoteFetchedAt.v2." + scope)
                .flatMap { try? decoder.decode([String: Date].self, from: $0) } ?? [:]
            accountCollectionTypes = defaults.data(forKey: "doki.collections.v2." + scope)
                .flatMap { try? decoder.decode([String: Int].self, from: $0) } ?? [:]
            accountCollectionRates = defaults.data(forKey: "doki.collectionRates.v1." + scope)
                .flatMap { try? decoder.decode([String: Int].self, from: $0) } ?? [:]
            accountCollectionTags = defaults.data(forKey: "doki.collectionTags.v1." + scope)
                .flatMap { try? decoder.decode([String: [String]].self, from: $0) } ?? [:]
            accountSubjectTags = defaults.data(forKey: "doki.subjectTags.v1." + scope)
                .flatMap { try? decoder.decode([String: [CatalogSubject.Tag]].self, from: $0) } ?? [:]
            accountSubjectMetaTags = defaults.data(forKey: "doki.subjectMetaTags.v1." + scope)
                .flatMap { try? decoder.decode([String: [String]].self, from: $0) } ?? [:]
            accountCollectionUpdatedAt = defaults.data(forKey: "doki.collectionUpdatedAt.v1." + scope)
                .flatMap { try? decoder.decode([String: Date].self, from: $0) } ?? [:]
            personalSeedHistory = defaults.data(forKey: "doki.seedHistory.v1." + scope)
                .flatMap { try? decoder.decode(Set<String>.self, from: $0) } ?? []
            personalRowSalt = defaults.integer(forKey: "doki.rowSalt.v1." + scope)
            personalDisplayedSeedIDs = defaults.stringArray(forKey: "doki.displayedSeeds.v1." + scope) ?? []
        }
        if !testing || ProcessInfo.processInfo.environment["DOKI_USE_PROVISIONED_SERVICES"] == "1" {
            let storedRelayHost = defaults.string(forKey: Keys.tmdbRelayHost) ?? ""
            tmdbRelayHost = TMDBImageRoute.normalizedRelayHost(storedRelayHost) ?? ""
            serviceCredentials = environment.credentialStore.services(importProvisioning: true)
            rebuildDirectTMDB()
            rebuildDirectDanmaku()
            // Leave guest mode when a provisioned Bangumi token was just imported,
            // so restoreBangumiAccess can verify it instead of short-circuiting.
            if environment.credentialStore.bangumiToken != nil { bangumiGuestMode = false }
        } else if hasBuiltInConfig {
            let storedRelayHost = defaults.string(forKey: Keys.tmdbRelayHost) ?? ""
            tmdbRelayHost = TMDBImageRoute.normalizedRelayHost(storedRelayHost) ?? ""
            serviceCredentials = environment.credentialStore.services(importProvisioning: false)
            rebuildDirectTMDB()
            rebuildDirectDanmaku()
        } else {
            TMDBImageRoute.configureRelay(host: nil, accessKey: nil)
        }
        if let data = defaults.data(forKey: "doki.source.subject-bindings.v1"),
           let bindings = try? decoder.decode([String: DirectSubjectSourceBinding].self, from: data) {
            subjectSourceBindings = bindings
        }
        preferredOnlineRules = defaults.stringArray(forKey: "doki.source.preferred.v1") ?? []
        if let data = defaults.data(forKey: "doki.source.bindings.v1"),
           let bindings = try? decoder.decode([String: DirectSourceBinding].self, from: data) {
            sourceBindings = bindings
        }
        if let data = defaults.data(forKey: "doki.manual-memory.v1"),
           let memories = try? decoder.decode([String: ManualSourceMemory].self, from: data) {
            manualMemories = memories
        }
        if defaults.object(forKey: "doki.remember-manual.v1") != nil {
            rememberManualSelection = defaults.bool(forKey: "doki.remember-manual.v1")
        }
        if let data = defaults.data(forKey: "doki.source-health.v2"),
           let health = try? decoder.decode([String: SourceHealth].self, from: data) {
            sourceHealth = health
        }
        disabledOnlineRuleIDs = Set(defaults.stringArray(forKey: "doki.sources.disabled.v1") ?? [])
        proxyRequiredRuleIDs = Set(defaults.stringArray(forKey: "doki.source.proxy-required.v1") ?? [])
        if let data = defaults.data(forKey: "doki.danmaku.offsets.v2"),
           let stored = try? decoder.decode([String: DanmakuSourceOffset].self, from: data) {
            danmakuOffsets = stored
        } else if let legacy = defaults.dictionary(forKey: "doki.danmaku.offsets.v1") as? [String: Double] {
            danmakuOffsets = legacy.mapValues { DanmakuSourceOffset(seconds: $0, updatedAt: .distantPast) }
        } else {
            danmakuOffsets = [:]
        }
        restoreUpgradeState(decoder: decoder)
        if let data = defaults.data(forKey: "doki.sync.bangumi-policy.v1"),
           let stored = try? decoder.decode(BangumiSyncPolicy.self, from: data) {
            bangumiSyncPolicy = stored
        }
        if let data = defaults.data(forKey: "doki.sync.categories.v1"),
           let stored = try? decoder.decode(SyncCategoriesConfig.self, from: data) {
            syncCategories = stored
        }
        restoreRemoteAIAPIKeysAvailableFlag()
        if !fixtureLaunch,
           let layoutData = defaults.data(forKey: Keys.discoveryLayout),
           let storedLayout = try? decoder.decode(DiscoverySectionLayout.self, from: layoutData) {
            discoverySectionLayout = storedLayout
        }
        restoreCatalog()
        restoreCalendarTimes()
        restoreDiscovery()
        restoreDiscoveryCuration()
        restoreSearchHistory()
        restoreSourceKeywordHints()
        restoreSyncQueue()
        restoreProgressSyncPersistence()
        restorePreferenceSyncPersistence()
        restoreContinuityTimestamps(startupScope: startupScope)
        hiddenContinueWatching = defaults.dictionary(forKey: Self.hiddenContinueWatchingKey) as? [String: Date] ?? [:]
        for intent in syncQueue.items where intent.scope == startupScope && intent.entity.hasPrefix("episode:") {
            manualWatchOverrides["bgm-ep-" + intent.entity.dropFirst("episode:".count)] = intent.value == 1
        }
        if !usesFixtures {
            restoreHomePreferenceValues(scope: nil)
            updateHomeSyncStorageScope()
            migrateLegacySourceBindingsForPreferenceSyncIfNeeded()
        }
        syncBlocklistKeySnapshot()
        #if DEBUG
        importPrivateServiceConfigurationIfPresent()
        #endif
        // The community 63-source catalog is retired. Drop any cached copy so
        // an upgraded install cannot silently restore the old, mostly-unplayable list.
        contentStore.remove("online-rules")
        installMaintainedSources()
        artworkBudgetMB = ArtworkCacheBudget.normalized(defaults.object(forKey: "doki.artworkBudgetMB.v1") as? Int ?? ArtworkCacheBudget.defaultMegabytes)
        applyFollowOverrides()
        applyAccountCollectionTypes()
        applyBangumiImageRoute()
    }

    @inline(never)
    func restoreContinuityTimestamps(startupScope: String?) {
        let decoder = JSONDecoder()
        let collectionStateKey = startupScope.map { "doki.collectionStateChangedAt.v1." + $0 } ?? "doki.collectionStateChangedAt.v1"
        collectionStateChangedAt = defaults.data(forKey: collectionStateKey)
            .flatMap { try? decoder.decode([String: Date].self, from: $0) } ?? [:]
        let manualWatchChangedKey = startupScope.map { "doki.manualWatchChangedAt.v1." + $0 } ?? "doki.manualWatchChangedAt.v1"
        manualWatchChangedAt = defaults.data(forKey: manualWatchChangedKey)
            .flatMap { try? decoder.decode([String: Date].self, from: $0) } ?? [:]
    }

    private func persistCollectionStateChangedAt() {
        let key = accountScope.map { "doki.collectionStateChangedAt.v1." + $0 } ?? "doki.collectionStateChangedAt.v1"
        if let data = try? JSONEncoder().encode(collectionStateChangedAt) {
            defaults.set(data, forKey: key)
        }
    }

    private func persistManualWatchChangedAt() {
        let key = accountScope.map { "doki.manualWatchChangedAt.v1." + $0 } ?? "doki.manualWatchChangedAt.v1"
        if let data = try? JSONEncoder().encode(manualWatchChangedAt) {
            defaults.set(data, forKey: key)
        }
    }

    private func persistReminderOverrides() {
        if let data = try? JSONEncoder().encode(reminderOverrides) {
            defaults.set(data, forKey: Keys.reminderOverrides)
        }
    }

    private func persistManualWatchOverrides() {
        let key = accountScope.map { "doki.watch.account." + $0 } ?? Self.deviceWatchKey
        defaults.set(manualWatchOverrides, forKey: key)
    }

    private func persistRemoteEpisodeStates() {
        guard let scope = accountScope else { return }
        if let data = try? JSONEncoder().encode(remoteEpisodeStates) {
            defaults.set(data, forKey: "doki.remoteEpisodes.v2." + scope)
        }
    }

    private func persistRemoteEpisodeStatesFetchedAt() {
        guard let scope = accountScope else { return }
        if let data = try? JSONEncoder().encode(remoteEpisodeStatesFetchedAt) {
            defaults.set(data, forKey: "doki.remoteFetchedAt.v2." + scope)
        }
    }

    public func persistAccountCollectionTypes() {
        guard let scope = accountScope else { return }
        if let data = try? JSONEncoder().encode(accountCollectionTypes) {
            defaults.set(data, forKey: "doki.collections.v2." + scope)
        }
    }

    public func persistAccountCollectionEpStatus() {
        guard let scope = accountScope else { return }
        if let data = try? JSONEncoder().encode(accountCollectionEpStatus) {
            defaults.set(data, forKey: "doki.collectionEpStatus.v1." + scope)
            if !usesFixtures {
                userDB.saveBlob(data, scope: scope, bucket: "bangumi", key: "ep_status")
            }
        }
    }

    public func persistAccountCollectionRates() {
        guard let scope = accountScope else { return }
        if let data = try? JSONEncoder().encode(accountCollectionRates) {
            defaults.set(data, forKey: "doki.collectionRates.v1." + scope)
        }
    }

    public func persistAccountCollectionTags() {
        guard let scope = accountScope else { return }
        if let data = try? JSONEncoder().encode(accountCollectionTags) {
            defaults.set(data, forKey: "doki.collectionTags.v1." + scope)
        }
    }

    public func persistAccountSubjectTags() {
        guard let scope = accountScope else { return }
        if let data = try? JSONEncoder().encode(accountSubjectTags) {
            defaults.set(data, forKey: "doki.subjectTags.v1." + scope)
        }
    }

    public func persistAccountSubjectMetaTags() {
        guard let scope = accountScope else { return }
        if let data = try? JSONEncoder().encode(accountSubjectMetaTags) {
            defaults.set(data, forKey: "doki.subjectMetaTags.v1." + scope)
        }
    }

    public func persistAccountCollectionUpdatedAt() {
        guard let scope = accountScope else { return }
        if let data = try? JSONEncoder().encode(accountCollectionUpdatedAt) {
            defaults.set(data, forKey: "doki.collectionUpdatedAt.v1." + scope)
        }
    }

    private func persistPersonalSeedHistory() {
        guard let scope = accountScope else { return }
        if let data = try? JSONEncoder().encode(personalSeedHistory) {
            defaults.set(data, forKey: "doki.seedHistory.v1." + scope)
        }
    }

    private func persistPersonalRowSalt() {
        guard let scope = accountScope else { return }
        defaults.set(personalRowSalt, forKey: "doki.rowSalt.v1." + scope)
    }

    private func persistPersonalDisplayedSeedIDs() {
        guard let scope = accountScope else { return }
        defaults.set(personalDisplayedSeedIDs, forKey: "doki.displayedSeeds.v1." + scope)
    }

    public func persistCachedAccount() {
        if let cachedAccount, let data = try? JSONEncoder().encode(cachedAccount) {
            defaults.set(data, forKey: Keys.cachedAccount)
        } else {
            defaults.removeObject(forKey: Keys.cachedAccount)
        }
    }

    private func persistDanmakuPreferences() {
        if let data = try? JSONEncoder().encode(danmakuPreferences) {
            defaults.set(data, forKey: Keys.danmakuPreferences)
        }
    }

    private func persistDanmakuMappings() {
        if let data = try? JSONEncoder().encode(danmakuMappings) {
            defaults.set(data, forKey: Keys.danmakuMappings)
        }
    }

    private func persistSources() {
        defaults.set(Array(enabledSourceIDs).sorted(), forKey: Keys.enabledSources)
    }

    private func persistTMDBRelayHost() {
        let normalized = TMDBImageRoute.normalizedRelayHost(tmdbRelayHost) ?? ""
        if normalized.isEmpty {
            defaults.removeObject(forKey: Keys.tmdbRelayHost)
        } else {
            defaults.set(normalized, forKey: Keys.tmdbRelayHost)
        }
    }

    private func persistBangumiRoute() {
        defaults.set(bangumiRouteMode.rawValue, forKey: Keys.bangumiRouteMode)
        if bangumiCustomRoot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            defaults.removeObject(forKey: Keys.bangumiCustomRoot)
        } else {
            defaults.set(bangumiCustomRoot, forKey: Keys.bangumiCustomRoot)
        }
        bangumiRoutePolicy.update(
            configuration: BangumiRouteConfiguration(
                mode: bangumiRouteMode,
                customRoot: effectiveBangumiCustomRoot,
                isBuiltInCustomRoot: isUsingBuiltInBangumiRoot
            )
        )
        bangumiRoutePolicy.resetTransport()
        environment.artworkCache.resetHostPreference()
        bangumiRouteLabel = bangumiRoutePolicy.preferredRoute.label
        bangumiRouteLatencyMilliseconds = nil
        bangumiRouteRevision += 1
        applyBangumiImageRoute()
        persistCatalog()
    }

    private enum Keys {
        static let progress = "doki.progress.v1"
        static let followOverrides = "doki.follow-overrides.v1"
        static let reminderOverrides = "doki.airing-reminders.v1"
        static let watchOverrides = "doki.watchOverrides.v1"
        static let cachedAccount = "doki.account.profile.v1"
        static let danmakuPreferences = "doki.danmaku-preferences.v1"
        static let danmakuPreferencesMigratedV2 = "doki.danmaku-preferences.migrated-v2"
        static let danmakuMappings = "doki.danmaku-mappings.v1"
        static let enabledSources = "doki.sources.enabled.v1"
        static let selectedSource = "doki.sources.selected.v1"
        static let hubURL = "doki.hub.url.v1"
        static let appearance = "doki.appearance.v1"
        static let tmdbLanguage = "doki.tmdb.language.v1"
        static let bangumiRouteMode = "doki.bangumi.route.v1"
        static let bangumiCustomRoot = "doki.bangumi.mirror.v1"
        static let tmdbRelayHost = "doki.tmdb.relay-host.v1"
        static let discoveryLayout = "doki.discover.layout.v1"
    }
}

private struct HubHealthPayload: Decodable {
    let status: String
    let hubVersion: String
}

public enum HubHealthClient {
    public static func version(from data: Data) throws -> String {
        guard let payload = try? JSONDecoder().decode(HubHealthPayload.self, from: data),
              payload.status == "ok", !payload.hubVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw HubHealthError.invalidResponse
        }
        return payload.hubVersion
    }

    public static func check(baseURL: URL) async throws -> String {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw HubHealthError.invalidURL
        }
        if !components.path.hasSuffix("/health") {
            components.path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            components.path = "/" + components.path + (components.path.isEmpty ? "health" : "/health")
            components.path = components.path.replacingOccurrences(of: "//", with: "/")
            if components.path == "/health" { /* expected */ }
        }
        guard let url = components.url else { throw HubHealthError.invalidURL }

        var request = URLRequest(url: url, timeoutInterval: 4)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw HubHealthError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw HubHealthError.httpStatus(http.statusCode)
        }
        return try version(from: data)
    }
}

private enum HubHealthError: LocalizedError {
    case invalidURL
    case invalidResponse
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL: "Hub 地址无效。"
        case .invalidResponse: "Hub 返回了无法识别的响应。"
        case .httpStatus(let status): "Hub 返回 HTTP \(status)。"
        }
    }
}
