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
    private func hasMissingBangumiSynopsis(_ subject: Subject) -> Bool {
        let raw = subject.synopsis.trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty || raw == "暂无简介" || raw == "暂无介绍"
    }

    private func hasChineseSynopsisText(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty
            && trimmed != "暂无简介"
            && trimmed != "暂无介绍"
            && SynopsisText.isPredominantlyChinese(trimmed)
    }

    /// True when a real catalog subject still lacks a Chinese synopsis and an
    /// enrichment pass (TMDB first, then Bangumi `/v0/subjects/{id}` fallback
    /// for lightweight `/calendar` entries) has not yet settled for it.
    func needsChineseSynopsis(for subject: Subject) -> Bool {
        guard !usesFixtures, subject.isRealCatalog else { return false }
        guard directTMDB != nil || hasMissingBangumiSynopsis(subject) else { return false }
        if synopsisEnrichmentSettledIDs.contains(subject.id) { return false }
        if hasChineseSynopsisText(rawDisplaySynopsis(for: subject)) {
            return false
        }
        return true
    }

    /// True while enrichment is in flight and the visible synopsis is still
    /// empty/placeholder/non-Chinese, so cards can show a synopsis skeleton.
    func isSynopsisResolving(for subject: Subject) -> Bool {
        guard !usesFixtures,
              subject.isRealCatalog,
              enrichingSynopsisSubjectIDs.contains(subject.id) else { return false }
        return !hasChineseSynopsisText(displaySynopsis(for: subject))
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
            if let overview = record.preferredOverview, hasChineseSynopsisText(overview) {
                synopsisEnrichmentSettledIDs.insert(subjectID)
            }
        }
    }

    /// Upgrades an empty / non-Chinese Bangumi synopsis through TMDB first, and
    /// falls back to Bangumi `/v0/subjects/{id}` when TMDB is unavailable, unmapped,
    /// or lacks a Chinese overview while the local subject still has an empty
    /// synopsis (typical for lightweight `/calendar` entries). Single-flight per
    /// subject and bounded to four concurrent network requests.
    func enrichSubjectMetadataIfNeeded(_ subjectID: String) async {
        guard !usesFixtures,
              let subject = subject(id: subjectID),
              subject.isRealCatalog,
              needsChineseSynopsis(for: subject) else { return }

        let language = tmdbLanguage
        var hasCachedTMDB = false
        if directTMDB != nil {
            if let cached = subjectEnrichments[subjectID], cached.matches(language: language) {
                publishSubjectEnrichment(cached, subjectID: subjectID)
                hasCachedTMDB = true
                if hasChineseSynopsisText(rawDisplaySynopsis(for: subject)) || !hasMissingBangumiSynopsis(subject) {
                    synopsisEnrichmentSettledIDs.insert(subjectID)
                    return
                }
            } else if let stored = catalogDB.subjectEnrichment(for: subjectID), stored.matches(language: language) {
                publishSubjectEnrichment(stored, subjectID: subjectID)
                hasCachedTMDB = true
                if hasChineseSynopsisText(rawDisplaySynopsis(for: subject)) || !hasMissingBangumiSynopsis(subject) {
                    synopsisEnrichmentSettledIDs.insert(subjectID)
                    return
                }
            }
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
        let readIdentity = catalogReadIdentity
        let gate = subjectEnrichmentGate
        let bgmSubjectID = subject.bgmSubjectId
        let isPinned = pinnedCatalogSubjectIDs.contains(subjectID)
        let tmdb = hasCachedTMDB ? nil : directTMDB
        let client = catalogClient
        subjectEnrichmentTokens[subjectID] = token
        enrichingSynopsisSubjectIDs.insert(subjectID)

        let task = Task { @MainActor [weak self] in
            await gate.acquire()
            guard let self else {
                await gate.release()
                return
            }
            if !Task.isCancelled {
                var tmdbFailed = false
                var gotChineseFromTMDB = false

                if let tmdb {
                    do {
                        let record = try await tmdb.subjectEnrichment(
                            subjectID: bgmSubjectID,
                            language: language
                        )
                        try Task.checkCancellation()
                        if configuration == self.serviceConfigurationRevision,
                           language == self.tmdbLanguage,
                           let record {
                            self.subjectEnrichments[subjectID] = record
                            self.catalogDB.saveSubjectEnrichment(
                                record,
                                for: subjectID,
                                isPinned: isPinned
                            )
                            self.publishSubjectEnrichment(record, subjectID: subjectID)
                            if let overview = record.preferredOverview,
                               self.hasChineseSynopsisText(overview) {
                                gotChineseFromTMDB = true
                            }
                        }
                    } catch is CancellationError {
                        // Retryable; do not mark settled.
                    } catch {
                        tmdbFailed = true
                    }
                }

                var bangumiFailed = false
                let latestBeforeFallback = self.subject(id: subjectID) ?? subject
                if !Task.isCancelled,
                   !tmdbFailed,
                   !gotChineseFromTMDB,
                   self.hasMissingBangumiSynopsis(latestBeforeFallback),
                   configuration == self.serviceConfigurationRevision,
                   readIdentity == self.catalogReadIdentity {
                    do {
                        let detail = try await client.subject(bgmSubjectID)
                        try Task.checkCancellation()
                        if configuration == self.serviceConfigurationRevision,
                           readIdentity == self.catalogReadIdentity {
                            self.mergeCatalog(detail)
                        }
                    } catch is CancellationError {
                        // Retryable; do not mark settled.
                    } catch {
                        bangumiFailed = true
                    }
                }

                if !Task.isCancelled,
                   configuration == self.serviceConfigurationRevision,
                   language == self.tmdbLanguage {
                    if tmdbFailed || bangumiFailed {
                        self.subjectEnrichmentFailures[subjectID] = .now
                    } else {
                        self.synopsisEnrichmentSettledIDs.insert(subjectID)
                        self.subjectEnrichmentFailures.removeValue(forKey: subjectID)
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
