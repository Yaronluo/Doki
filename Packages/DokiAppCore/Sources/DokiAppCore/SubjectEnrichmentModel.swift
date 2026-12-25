import Foundation
import DokiCore

/// Bounded-concurrency gate for viewport-driven TMDB metadata enrichment.
/// A dense grid may request dozens of cards at once; at most four network
/// enrichments run concurrently while the rest wait in FIFO order.
actor SubjectEnrichmentConcurrencyGate {
    private let limit: Int
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) {
        self.limit = max(1, limit)
    }

    func acquire() async {
        if active < limit {
            active += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if waiters.isEmpty {
            active = max(0, active - 1)
        } else {
            let next = waiters.removeFirst()
            next.resume()
        }
    }
}

@MainActor
public extension AppModel {
    /// True when a real catalog subject still lacks a Chinese synopsis and a
    /// TMDB enrichment pass has not yet settled for it.
    func needsChineseSynopsis(for subject: Subject) -> Bool {
        guard !usesFixtures, subject.isRealCatalog, directTMDB != nil else { return false }
        if synopsisEnrichmentSettledIDs.contains(subject.id) { return false }
        let current = displaySynopsis(for: subject)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.isEmpty,
           current != "暂无简介",
           SynopsisText.isPredominantlyChinese(current) {
            return false
        }
        return true
    }

    /// True while enrichment is in flight and the visible synopsis is still
    /// empty/placeholder/non-Chinese, so cards can show a synopsis skeleton.
    func isSynopsisResolving(for subject: Subject) -> Bool {
        guard !usesFixtures,
              subject.isRealCatalog,
              directTMDB != nil,
              enrichingSynopsisSubjectIDs.contains(subject.id) else { return false }
        let current = displaySynopsis(for: subject)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return current.isEmpty
            || current == "暂无简介"
            || !SynopsisText.isPredominantlyChinese(current)
    }

    /// Publishes one enrichment record into all observed overview/tagline maps.
    func publishSubjectEnrichment(_ record: SubjectTMDBEnrichment, subjectID: String) {
        subjectEnrichments[subjectID] = record
        if let show = record.showOverview?.trimmingCharacters(in: .whitespacesAndNewlines),
           !show.isEmpty,
           tmdbShowOverviewBySubject[subjectID] != show {
            tmdbShowOverviewBySubject[subjectID] = show
        }
        if let season = record.subjectOverview?.trimmingCharacters(in: .whitespacesAndNewlines),
           !season.isEmpty,
           tmdbSeasonOverviewBySubject[subjectID] != season {
            tmdbSeasonOverviewBySubject[subjectID] = season
        }
        if let overview = record.preferredOverview,
           tmdbOverviewBySubject[subjectID] != overview {
            tmdbOverviewBySubject[subjectID] = overview
        }
        if let tagline = record.tagline?.trimmingCharacters(in: .whitespacesAndNewlines),
           !tagline.isEmpty,
           tmdbTaglineBySubject[subjectID] != tagline {
            tmdbTaglineBySubject[subjectID] = tagline
        }
    }

    /// Hydrates persisted enrichment records from SQLite synchronously so frame 0
    /// already has overviews/taglines without waiting for detail or still loads.
    func hydrateSubjectEnrichmentsFromCatalogDB() {
        let language = tmdbLanguage
        let records = catalogDB.allSubjectEnrichments(limit: 800)
        subjectEnrichments = records
        for (subjectID, record) in records where record.matches(language: language) {
            publishSubjectEnrichment(record, subjectID: subjectID)
            synopsisEnrichmentSettledIDs.insert(subjectID)
        }
    }

    /// Upgrades an empty / non-Chinese Bangumi synopsis from TMDB through the
    /// independent persistent enrichment layer. Single-flight per subject and
    /// bounded to four concurrent network requests.
    func enrichSubjectMetadataIfNeeded(_ subjectID: String) async {
        guard !usesFixtures,
              let subject = subject(id: subjectID),
              subject.isRealCatalog,
              needsChineseSynopsis(for: subject),
              let tmdb = directTMDB else { return }

        let language = tmdbLanguage
        if let cached = subjectEnrichments[subjectID], cached.matches(language: language) {
            publishSubjectEnrichment(cached, subjectID: subjectID)
            synopsisEnrichmentSettledIDs.insert(subjectID)
            return
        }
        if let stored = catalogDB.subjectEnrichment(for: subjectID), stored.matches(language: language) {
            publishSubjectEnrichment(stored, subjectID: subjectID)
            synopsisEnrichmentSettledIDs.insert(subjectID)
            return
        }
        if let existing = subjectEnrichmentTasks[subjectID] {
            await existing.value
            return
        }
        if let failedAt = subjectEnrichmentFailures[subjectID],
           Date.now.timeIntervalSince(failedAt) < subjectEnrichmentRetryCooldown {
            return
        }

        let token = UUID()
        let configuration = serviceConfigurationRevision
        let gate = subjectEnrichmentGate
        let bgmSubjectID = subject.bgmSubjectId
        let isPinned = pinnedCatalogSubjectIDs.contains(subjectID)
        subjectEnrichmentTokens[subjectID] = token
        enrichingSynopsisSubjectIDs.insert(subjectID)

        let task = Task { @MainActor [weak self] in
            await gate.acquire()
            guard let self else {
                await gate.release()
                return
            }
            if !Task.isCancelled {
                do {
                    let record = try await tmdb.subjectEnrichment(
                        subjectID: bgmSubjectID,
                        language: language
                    )
                    try Task.checkCancellation()
                    if configuration == self.serviceConfigurationRevision,
                       language == self.tmdbLanguage {
                        if let record {
                            self.subjectEnrichments[subjectID] = record
                            self.catalogDB.saveSubjectEnrichment(
                                record,
                                for: subjectID,
                                isPinned: isPinned
                            )
                            self.publishSubjectEnrichment(record, subjectID: subjectID)
                            self.synopsisEnrichmentSettledIDs.insert(subjectID)
                            self.subjectEnrichmentFailures.removeValue(forKey: subjectID)
                        } else {
                            // Confirmed no-mapping result: settle without persisting
                            // an empty record so a map update can enrich later.
                            self.synopsisEnrichmentSettledIDs.insert(subjectID)
                            self.subjectEnrichmentFailures.removeValue(forKey: subjectID)
                        }
                    }
                } catch is CancellationError {
                    // Retryable; do not mark settled.
                } catch {
                    if configuration == self.serviceConfigurationRevision,
                       language == self.tmdbLanguage {
                        self.subjectEnrichmentFailures[subjectID] = .now
                    }
                }
            }
            await gate.release()
            if self.subjectEnrichmentTokens[subjectID] == token {
                self.subjectEnrichmentTokens[subjectID] = nil
                self.subjectEnrichmentTasks[subjectID] = nil
                self.enrichingSynopsisSubjectIDs.remove(subjectID)
            }
        }
        subjectEnrichmentTasks[subjectID] = task
        await task.value
    }
}
