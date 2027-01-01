import Foundation
import DokiCore
import DokiDanmaku

public enum ResumePolicy: String, Codable, Sendable {
    /// Keep the current position only when the previous line is the same site episode.
    case automatic
    /// User explicitly asked to continue at `startAt`.
    case always
    /// User explicitly asked to start from the beginning.
    case never
}

public enum DirectSourceProvenance: String, Codable {
    case auto
    case manual
    case memoryRestore
    case autoRecovery
    case manualTemporary
}

public struct DirectSourceSelection: Identifiable, Sendable {
    public let id: UUID
    public let subject: Subject
    public let episode: Episode
    public let startAt: Double?
    public var autoStart: Bool
    public var excludedCandidates: Set<String>
    public var recoveryCount: Int
    public var previousSourceID: String?
    public var resumePolicy: ResumePolicy

    public init(
        id: UUID = UUID(),
        subject: Subject,
        episode: Episode,
        startAt: Double?,
        autoStart: Bool = true,
        excludedCandidates: Set<String> = [],
        recoveryCount: Int = 0,
        previousSourceID: String? = nil,
        resumePolicy: ResumePolicy = .automatic
    ) {
        self.id = id
        self.subject = subject
        self.episode = episode
        self.startAt = startAt
        self.autoStart = autoStart
        self.excludedCandidates = excludedCandidates
        self.recoveryCount = recoveryCount
        self.previousSourceID = previousSourceID
        self.resumePolicy = resumePolicy
    }
}
public struct DirectSourceBinding: Codable, Sendable {
    public let ruleID: String
    public let subject: OnlineSourceSubject
    public let episode: OnlineSourceEpisode
    public let bgmEpisodeID: Int
    public let revision: Int
    public var provenance: String?
    /// When this line was actually chosen/used. Used to merge the same
    /// subject's binding across devices; a memory replay must preserve it.
    public var updatedAt: Date?
}

public struct DirectSubjectSourceBinding: Codable, Sendable {
    public var binding: DirectSourceBinding
    public var bgmSort: Double
    public var updatedAt: Date?
}
public struct DirectPlaybackOrigin: Sendable {
    public let rule: OnlineSourceRule
    public let episode: OnlineSourceEpisode
    public var candidate: OnlinePlaybackCandidate? = nil
    public var excludedCandidates: Set<String> = []
    public var recoveryCount = 0
    public var playbackFailed = false
    public var playbackConfirmed = false
    var uncommittedSelection: (episode: Episode, confirmed: [OnlineSourceEpisode])?
}

public struct SourceKeywordHint: Codable, Sendable {
    public let keyword: String
    public let date: Date
}

public extension AppModel {
    /// Record key used inside the existing `source_policy` preference kind.
    /// Old clients ignore these per-subject records; new clients merge them
    /// without a SyncServer schema/protocol migration.
    nonisolated static func sourceBindingRecordKey(subjectID: String) -> String {
        "binding:" + subjectID
    }

    nonisolated static func sourceBindingSubjectID(recordKey: String) -> String? {
        let prefix = "binding:"
        guard recordKey.hasPrefix(prefix) else { return nil }
        let value = String(recordKey.dropFirst(prefix.count))
        return value.isEmpty ? nil : value
    }

    /// Persist the last successfully used line for one subject and mark it for
    /// cross-device sync. `at` is the actual choice time; replaying a memory
    /// must pass its original timestamp instead of bumping it to now.
    func noteSourceBinding(
        episodeID: String,
        subjectID: String,
        bgmEpisodeID: Int,
        bgmSort: Double,
        rule: OnlineSourceRule,
        sourceSubject: OnlineSourceSubject,
        sourceEpisode: OnlineSourceEpisode,
        provenance: DirectSourceProvenance,
        at date: Date = .now,
        markDirty: Bool = true
    ) {
        let previous = subjectSourceBindings[subjectID]
        let sameLine = previous?.binding.ruleID == rule.id
            && previous?.binding.subject.url == sourceSubject.url
            && previous?.binding.episode.url == sourceEpisode.url
        // A memory replay must not turn an old choice into a new edit. Only
        // seed/sync it when this subject had no binding yet, or when the line
        // itself actually changed.
        let shouldMark = markDirty
            && (provenance != .memoryRestore || previous == nil || !sameLine)
        let effectiveDate = max(date, previous?.updatedAt ?? .distantPast)
        let binding = DirectSourceBinding(
            ruleID: rule.id,
            subject: sourceSubject,
            episode: sourceEpisode,
            bgmEpisodeID: bgmEpisodeID,
            revision: max(sourceBindings[episodeID]?.revision ?? 0, previous?.binding.revision ?? 0) + 1,
            provenance: provenance.rawValue,
            updatedAt: effectiveDate
        )
        sourceBindings[episodeID] = binding
        subjectSourceBindings[subjectID] = DirectSubjectSourceBinding(
            binding: binding,
            bgmSort: bgmSort,
            updatedAt: effectiveDate
        )
        guard shouldMark, !usesFixtures else { return }
        markPreferenceDirty(kind: .sourcePolicy, recordKey: Self.sourceBindingRecordKey(subjectID: subjectID))
        scheduleDebouncedPreferenceSync()
    }

    /// One-time upgrade path for bindings written before cross-device source
    /// handoff existed. They are still local-only, so mark them dirty with
    /// their actual choice time; otherwise an already-synced device would
    /// never upload them (`makePushSnapshot` only sends dirty keys).
    func migrateLegacySourceBindingsForPreferenceSyncIfNeeded() {
        guard !usesFixtures else { return }
        let scopeName = homeSyncStorageScope ?? "device"
        let flagKey = "doki.sync.source-bindings-migrated.v1." + scopeName
        guard defaults.object(forKey: flagKey) == nil else { return }
        defaults.set(true, forKey: flagKey)
        guard syncCategories.syncSources, !subjectSourceBindings.isEmpty else { return }
        for (subjectID, memory) in subjectSourceBindings {
            let date = memory.updatedAt
                ?? memory.binding.updatedAt
                ?? progress.latestPosition(forSubject: subjectID)?.updatedAt
                ?? Date(timeIntervalSince1970: 1)
            preferenceSyncState.markRecorded(
                kind: .sourcePolicy,
                recordKey: Self.sourceBindingRecordKey(subjectID: subjectID),
                at: date
            )
        }
        persistPreferenceSyncState()
        persistHomePreferenceValues(scope: homeSyncStorageScope)
        scheduleDebouncedPreferenceSync()
    }

    func restoreSourceKeywordHints() {
        guard !sourceKeywordHintsLoaded else { return }
        sourceKeywordHintsLoaded = true
        guard let data = contentStore.read("source-keyword-hints"),
              let decoded = try? JSONDecoder().decode([String: SourceKeywordHint].self, from: data) else { return }
        sourceKeywordHints = decoded.filter { Date.now.timeIntervalSince($0.value.date) < 45 * 86400 }
    }

    func sourceKeywordHint(ruleID: String, subjectID: String) -> String? {
        restoreSourceKeywordHints()
        return sourceKeywordHints["\(ruleID)|\(subjectID)"]?.keyword
    }

    func preferredSourceKeywords(ruleIDs: [String], subjectID: String) -> [String: String] {
        var result: [String: String] = [:]
        for ruleID in ruleIDs {
            if let keyword = sourceKeywordHint(ruleID: ruleID, subjectID: subjectID) { result[ruleID] = keyword }
        }
        return result
    }

    func rememberSourceKeyword(_ keyword: String, ruleID: String, subjectID: String) {
        restoreSourceKeywordHints()
        let value = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        sourceKeywordHints["\(ruleID)|\(subjectID)"] = SourceKeywordHint(keyword: value, date: .now)
        if sourceKeywordHints.count > 240 {
            let oldest = sourceKeywordHints.sorted { $0.value.date < $1.value.date }
            for entry in oldest.prefix(sourceKeywordHints.count - 200) {
                sourceKeywordHints.removeValue(forKey: entry.key)
            }
        }
        contentStore.write(sourceKeywordHints, key: "source-keyword-hints")
    }

    func automaticallyFindPlayback(_ selection: DirectSourceSelection) async {
        let interval = DokiPerformance.signposter.beginInterval("Resolve episode source", id: DokiPerformance.signposter.makeSignpostID())
        defer { DokiPerformance.signposter.endInterval("Resolve episode source", interval) }
        let generation = UUID(); playbackSearchGeneration = generation
        automaticPlaybackBusy = true; automaticPlaybackError = nil
        automaticPlaybackStatus = "正在查找本集可用线路"
        prePlaySyncTask?.cancel()
        prePlaySyncTask = Task { @MainActor [weak self] in
            await self?.prePlayMicroSync(timeoutMilliseconds: 800)
        }
        playbackCandidates = []
        playbackMatches = []
        playbackMatchEpisodeID = nil
        sourceSearchOutcomes = [:]
        sourceSearchStates = [:]
        defer { if playbackSearchGeneration == generation { automaticPlaybackBusy = false } }
        do {
            if selection.subject.isRealCatalog, (catalogSubjects[selection.subject.id]?.aliases ?? selection.subject.aliases ?? []).isEmpty {
                await refreshSubjectMetadata(selection.subject.id)
            }
            // Explicit prequel/sequel names widen the search and let the matcher
            // reject other seasons; the request is cached by CatalogClient.
            await ensureSourceSeriesHints(for: selection.subject)
            try Task.checkCancellation()
            guard playbackSearchGeneration == generation, sourceSelection?.id == selection.id else { return }
            if onlineRules.isEmpty { await loadOnlineRules() }
            try Task.checkCancellation()

            // Pull the newest progress and source/preference binding from the
            // other device before deciding which line to use. The task has an
            // internal 800 ms cap and usually finishes during catalog metadata
            // refresh, so this is not an unbounded playback delay.
            if let prePlaySyncTask {
                await prePlaySyncTask.value
                self.prePlaySyncTask = nil
            }
            try Task.checkCancellation()
            guard playbackSearchGeneration == generation, sourceSelection?.id == selection.id else { return }
            let activeRules = onlineRules.filter { $0.supported && !disabledOnlineRuleIDs.contains($0.id) }
            if activeRules.isEmpty {
                automaticPlaybackError = onlineRules.isEmpty
                    ? "尚未添加片源订阅。Doki 不内置片源，请前往「设置 → 播放源」添加聚合订阅链接后再播放。"
                    : "当前所有片源规则均已停用，请前往「设置 → 播放源」启用至少一个站点。"
                return
            }

            let exactBinding = sourceBindings[selection.episode.id]
                .flatMap { $0.bgmEpisodeID == selection.episode.bgmEpisodeId ? $0 : nil }
            let subjectMemory = subjectSourceBindings[selection.subject.id]
            let manualMemory = manualMemories[selection.subject.id]
            let coolingRuleID: String? = manualMemory.flatMap { memory in
                guard let until = memory.unavailableUntil, until > .now else { return nil }
                return memory.ruleID
            }
            let bindingChoice: (binding: DirectSourceBinding, bgmSort: Double, exact: Bool)? = {
                let usableExact = exactBinding.flatMap { binding in
                    binding.ruleID != coolingRuleID
                        && activeRules.contains(where: { $0.id == binding.ruleID }) ? binding : nil
                }
                let usableSubject = subjectMemory.flatMap { memory in
                    memory.binding.ruleID != coolingRuleID
                        && activeRules.contains(where: { $0.id == memory.binding.ruleID }) ? memory : nil
                }
                let exactDate = usableExact?.updatedAt ?? .distantPast
                let subjectDate = usableSubject?.updatedAt ?? usableSubject?.binding.updatedAt ?? .distantPast
                if let usableExact, exactDate >= subjectDate {
                    return (usableExact, selection.episode.sort, true)
                }
                if let usableSubject {
                    return (usableSubject.binding, usableSubject.bgmSort, false)
                }
                if let usableExact {
                    return (usableExact, selection.episode.sort, true)
                }
                return nil
            }()
            let bindingDate = bindingChoice?.binding.updatedAt ?? .distantPast
            let preferManualMemory = manualMemory.map {
                ($0.choiceAt ?? .distantPast) >= bindingDate
            } ?? true

            // A manual memory is the most specific user intent only when it is
            // at least as new as the synced last-used binding. A pure replay
            // must not make an old local choice win forever.
            if let memory = manualMemory,
               (bindingChoice == nil || preferManualMemory),
               coolingRuleID == nil {
                await updatePlaybackSearchStatus("正在还原上次手动线路", selectionID: selection.id, generation: generation)
                let replay = try await playbackCoordinator.replayManual(
                    memory, targetSort: selection.episode.sort, rules: activeRules,
                    excluding: selection.excludedCandidates
                )
                try Task.checkCancellation()
                if case let .hit(result, updated) = replay {
                    guard playbackSearchGeneration == generation, sourceSelection?.id == selection.id else { return }
                    presentDirectAsset(result.asset, selection: selection, source: result.candidate.rule,
                                       sourceEpisode: result.candidate.episode, sourceSubject: result.candidate.subject,
                                       provenance: .memoryRestore, sourceChoiceDate: memory.updatedAt)
                    commitManualMemory(updated, expected: memory)
                    return
                }
                if case let .miss(miss) = replay {
                    if miss.invalidatesMemory {
                        clearManualMemory(subjectID: selection.subject.id)
                    } else if miss.countsAsFailure {
                        recordManualReplayMiss(memory)
                    } else if let seconds = miss.cooldownSeconds {
                        deferManualMemory(memory, seconds: seconds)
                    }
                }
            }

            // A replay miss may have just put the same line into cooldown.
            // Do not immediately retry it through the generic binding path.
            var effectiveBindingChoice = bindingChoice
            if let memory = manualMemories[selection.subject.id],
               let until = memory.unavailableUntil, until > .now,
               effectiveBindingChoice?.binding.ruleID == memory.ruleID {
                effectiveBindingChoice = nil
            }

            let remembered: OnlinePlaybackCandidate? = effectiveBindingChoice.flatMap { choice in
                activeRules.first { $0.id == choice.binding.ruleID }.map {
                    OnlinePlaybackCandidate(rule: $0, subject: choice.binding.subject, episode: choice.binding.episode)
                }
            }
            let mappedNumber: Double?
            if let choice = effectiveBindingChoice {
                if choice.exact {
                    mappedNumber = choice.binding.episode.number
                } else {
                    mappedNumber = subjectMemory.flatMap { memory in
                        memory.binding.episode.number.map { $0 + selection.episode.sort - memory.bgmSort }
                    }
                }
            } else {
                mappedNumber = nil
            }
            let context = sourceMatchContext(for: selection.subject, episode: selection.episode)
            let keywordHints = preferredSourceKeywords(ruleIDs: activeRules.map(\.id), subjectID: selection.subject.id)
            let rememberedBgmSort = effectiveBindingChoice?.exact == true ? selection.episode.sort : subjectMemory?.bgmSort
            let result = try await playbackCoordinator.find(titles: [selection.subject.title, selection.subject.originalTitle],
                number: selection.episode.sort, rules: activeRules, remembered: remembered, rememberedNumber: mappedNumber,
                rememberedBgmSort: rememberedBgmSort,
                preferredRuleIDs: preferredOnlineRules, excluding: selection.excludedCandidates, health: sourceHealth,
                context: context, keywordHints: keywordHints,
                selectionPreferences: sourceSelectionPreferences) { [weak self] status in
                    await self?.updatePlaybackSearchStatus(status, selectionID: selection.id, generation: generation)
                } onCandidates: { [weak self] candidates in
                    await self?.appendPlaybackCandidates(candidates, selectionID: selection.id, generation: generation)
                } onMatches: { [weak self] matches in
                    await self?.appendPlaybackMatches(matches, selectionID: selection.id, generation: generation)
                } onSourceOutcome: { [weak self] outcome in
                    await self?.updateSourceOutcome(outcome, episodeID: selection.episode.id, selectionID: selection.id, generation: generation)
                    if let keyword = outcome.matchedKeyword {
                        await self?.rememberSourceKeyword(keyword, ruleID: outcome.ruleID, subjectID: selection.subject.id)
                    }
                } onAttempt: { [weak self] ruleID, stage, success, probe in
                    await self?.recordSourceAttempt(ruleID, stage: stage, success: success, probe: probe, generation: generation)
                }
            try Task.checkCancellation()
            guard playbackSearchGeneration == generation, sourceSelection?.id == selection.id else { return }
            let usedRemembered = remembered.map {
                result.candidate.rule.id == $0.rule.id
                    && result.candidate.subject.url == $0.subject.url
            } ?? false
            presentDirectAsset(result.asset, selection: selection, source: result.candidate.rule,
                               sourceEpisode: result.candidate.episode, sourceSubject: result.candidate.subject,
                               provenance: usedRemembered ? .memoryRestore : .auto,
                               sourceChoiceDate: usedRemembered ? bindingDate : nil)
        } catch is CancellationError { } catch {
            guard playbackSearchGeneration == generation, sourceSelection?.id == selection.id else { return }
            automaticPlaybackStatus = "未找到可自动播放的确定匹配"
            automaticPlaybackError = (error as? any LocalizedError)?.errorDescription ?? "暂时没有找到可用线路"
        }
    }

    func episodeCoordinates(for episode: Episode, in subject: Subject? = nil) -> EpisodeCoordinates {
        let resolvedSubject = subject ?? self.subject(id: episode.subjectID)
        let list = resolvedSubject.map { episodes(for: $0) } ?? []
        return EpisodeCoordinates.resolve(
            for: episode,
            in: list,
            declaredTotalEpisodes: resolvedSubject?.totalEpisodes
        )
    }

    func episodeShortLabel(for episode: Episode, in subject: Subject? = nil) -> String {
        let resolvedSubject = subject ?? self.subject(id: episode.subjectID)
        return EpisodeDisplayFormatter.shortLabel(
            for: episode,
            isMovie: EpisodeDisplayFormatter.isMovieSubject(resolvedSubject)
        )
    }

    func episodeBadge(for episode: Episode, in subject: Subject? = nil) -> String {
        let resolvedSubject = subject ?? self.subject(id: episode.subjectID)
        return EpisodeDisplayFormatter.badge(
            for: episode,
            isMovie: EpisodeDisplayFormatter.isMovieSubject(resolvedSubject)
        )
    }

    func episodeFullLine(for episode: Episode, in subject: Subject? = nil) -> String {
        let resolvedSubject = subject ?? self.subject(id: episode.subjectID)
        let coords = episodeCoordinates(for: episode, in: resolvedSubject)
        let title = displayEpisodeTitle(for: episode, subjectID: episode.subjectID)
        return EpisodeDisplayFormatter.fullLine(
            for: episode,
            displayTitle: title,
            ordinal: coords.withinSubjectOrdinal,
            isMovie: EpisodeDisplayFormatter.isMovieSubject(resolvedSubject)
        )
    }

    func episodeMatchingLabel(for episode: Episode, in subject: Subject? = nil) -> String {
        let resolvedSubject = subject ?? self.subject(id: episode.subjectID)
        let coords = episodeCoordinates(for: episode, in: resolvedSubject)
        return EpisodeDisplayFormatter.matchingLabel(
            coordinates: coords,
            isMovie: EpisodeDisplayFormatter.isMovieSubject(resolvedSubject)
        )
    }

    func sourceMatchContext(for subject: Subject, episode: Episode) -> SourceMatchContext {
        let coords = episodeCoordinates(for: episode, in: subject)
        let ep: Double? = coords.isContinuation
            ? coords.withinSubjectOrdinal.map(Double.init)
            : (abs(Double(episode.number) - episode.sort) > 0.001 ? Double(episode.number) : nil)
        var seen = Set<String>()
        let aliases = ((catalogSubjects[subject.id]?.aliases ?? []) + (subject.aliases ?? [])).filter { seen.insert($0).inserted }
        let hints = sourceSeriesHints[subject.id]
        return SourceMatchContext(
            searchNames: [subject.title, subject.originalTitle],
            aliases: aliases,
            seriesNames: hints?.seriesNames ?? [],
            otherWorkNames: hints?.otherWorkNames ?? [],
            year: subject.year > 0 ? subject.year : nil,
            totalEpisodes: subject.totalEpisodes > 0 ? subject.totalEpisodes : nil,
            sort: episode.sort,
            ep: ep,
            medium: subject.season,
            splitSeason: coords.isContinuation || ep != nil,
            seasonSpan: coords.seasonSpan
        )
    }

    func playbackNeedsEpisodeConfirmation(_ episode: Episode) -> Bool {
        let prefix = "\(episode.id)|"
        let outcomes = sourceSearchOutcomes.filter { $0.key.hasPrefix(prefix) }.values
        let awaitingConfirmation: Set<EpisodeSourceStatus> = [.nameNeedsConfirmation, .seasonConflict, .episodeUnmapped, .ambiguous]
        return !outcomes.contains { $0.status.group == 0 }
            && outcomes.contains { awaitingConfirmation.contains($0.status) }
    }

    /// Loads explicit series relations once per subject. One Bangumi relations
    /// request gives the names of every prequel/sequel; no per-season subject
    /// requests are needed for naming.
    func ensureSourceSeriesHints(for subject: Subject) async {
        guard !usesFixtures, subject.isRealCatalog, subject.bgmSubjectId > 0 else { return }
        let key = subject.id
        if sourceSeriesHints[key] != nil { return }
        if let failed = sourceSeriesHintFailures[key], Date.now.timeIntervalSince(failed) < 600 { return }
        guard sourceSeriesHintLoading.insert(key).inserted else { return }
        defer { sourceSeriesHintLoading.remove(key) }
        // Series names improve the search but must never hold playback for the
        // catalog timeout; the plan still works without them.
        let client = catalogClient
        let bgmID = subject.bgmSubjectId
        let relations: [CatalogRelation]? = await withTaskGroup(of: [CatalogRelation]?.self) { group in
            group.addTask { try? await client.relations(bgmID) }
            group.addTask {
                try? await Task.sleep(for: .seconds(3))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let relations else {
            sourceSeriesHintFailures[key] = .now
            return
        }
        let seriesRelations: Set<String> = ["前传", "续集", "续篇", "前篇", "后篇", "系列", "相同世界观"]
        let names = relations
            .filter { $0.type == 2 && seriesRelations.contains($0.relation) }
            .flatMap { relation -> [String] in
                [relation.name, relation.name_cn ?? ""].filter { !$0.isEmpty }
            }
        let latest = catalogSubjects[key] ?? subject
        sourceSeriesHints[key] = SourceSeriesHints(ownNames: latest.allNames, relatedNames: names)
        sourceSeriesHintFailures[key] = nil
    }
    private func updatePlaybackSearchStatus(_ status: String, selectionID: UUID, generation: UUID) {
        guard sourceSelection?.id == selectionID, playbackSearchGeneration == generation else { return }
        automaticPlaybackStatus = status
    }
    func isOnlineRuleEnabled(_ ruleID: String) -> Bool {
        !disabledOnlineRuleIDs.contains(ruleID)
    }

    func setOnlineRule(_ ruleID: String, enabled: Bool) {
        guard isOnlineRuleEnabled(ruleID) != enabled else { return }
        if enabled { disabledOnlineRuleIDs.remove(ruleID) } else { disabledOnlineRuleIDs.insert(ruleID) }
        // A cached "disabled" result must not survive re-enabling a site, and
        // an in-flight scan must stop requesting a site the user just disabled.
        sourceAuditCache.removeAll()
        if sourceAuditKey != nil { stopSourceAudit() }
        sourceQualityRevision &+= 1
    }

    func ruleRequiresProxy(_ ruleID: String) -> Bool {
        proxyRequiredRuleIDs.contains(ruleID)
    }

    func markRuleRequiresProxy(_ ruleID: String) {
        guard !ruleID.isEmpty, !proxyRequiredRuleIDs.contains(ruleID) else { return }
        proxyRequiredRuleIDs.insert(ruleID)
        if proxyRequiredRuleIDs.count > 80 {
            proxyRequiredRuleIDs = Set(proxyRequiredRuleIDs.prefix(60))
        }
    }

    private func recordSourceAttempt(_ ruleID: String, stage: SourceAttemptStage, success: Bool,
                                     probe: SourceMediaProbe?, generation: UUID) {
        guard playbackSearchGeneration == generation else { return }
        var health = sourceHealth[ruleID] ?? SourceHealth()
        health.recordStage(stage, success: success, probe: probe)
        sourceHealth[ruleID] = health
    }

    /// Inline switching retains the cover identity but changes the item/session
    /// owner. In-place episode switches are still the same player session and
    /// the same subject; only a different subject must not overwrite it.
    func activatePlaybackRoute(_ route: PlaybackRoute) {
        guard playerRoute?.subjectID == route.subjectID else { return }
        activePlaybackRouteID = route.id
    }

    func recordSourcePlayback(_ report: SourcePlaybackReport, route: PlaybackRoute) {
        guard playerRoute != nil, activePlaybackRouteID == route.id, let origin = directPlaybackOrigins[route.id] else { return }
        var health = sourceHealth[origin.rule.id] ?? SourceHealth()
        health.recordPlayback(report)
        sourceHealth[origin.rule.id] = health
        if report.failureStage != nil {
            directPlaybackOrigins[route.id]?.playbackFailed = true
            episodeFailedRuleIDs[route.episodeID, default: []].insert(origin.rule.id)
            if let existingBinding = sourceBindings[route.episodeID],
               existingBinding.ruleID == origin.rule.id,
               existingBinding.episode == origin.episode {
                sourceBindings[route.episodeID] = nil
            }
            if let memory = manualMemories[route.subjectID], memory.ruleID == origin.rule.id {
                recordManualReplayMiss(memory)
            }
        } else if report.playedSeconds >= 1 {
            directPlaybackOrigins[route.id]?.playbackFailed = false
            directPlaybackOrigins[route.id]?.playbackConfirmed = true
            episodeFailedRuleIDs[route.episodeID]?.remove(origin.rule.id)
        }
        // Playback evidence belongs to the episode that is actually playing.
        let auditMatchesEpisode = sourceAuditMatchesEpisode(route.episodeID)
        if (report.playedSeconds >= 1 || report.failureStage != nil), auditMatchesEpisode {
            let previous = episodeSourceChecks[origin.rule.id]
            let sameResource = previous?.candidate?.subject == origin.candidate?.subject
                && previous?.candidate?.episode == origin.episode
            // Rule-wide health may describe another work or channel. Only the
            // current resource's evidence can fill missing playback dimensions.
            var probe = sameResource ? (previous?.probe ?? .init()) : .init()
            if report.width > 0 { probe.width = report.width }
            if report.height > 0 { probe.height = report.height }
            let fallbackMatches = playbackMatchEpisodeID == route.episodeID
                ? playbackMatches.filter { $0.rule.id == origin.rule.id } : []
            let retainedMatches = (previous?.matches.isEmpty == false) ? (previous?.matches ?? []) : fallbackMatches
            let retainedEpisodes = retainedSourceEpisodes(previous, matches: retainedMatches,
                subject: origin.candidate?.subject, selected: origin.episode, confirmed: [origin.episode])
            episodeSourceChecks[origin.rule.id] = .init(ruleID: origin.rule.id,
                status: report.failureStage == nil ? .played : .failed,
                reason: report.failureStage == nil ? "" : "实播失败，请换源",
                probe: probe, candidate: origin.candidate,
                episodes: retainedEpisodes, matches: retainedMatches)
            sourceQualityRevision &+= 1
        }
    }

    /// A site's other works remain alternative matches, never this work's
    /// episode list. Single-item bindings must retain the selected page too.
    private func retainedSourceEpisodes(_ previous: EpisodeSourceCheck?, matches: [OnlinePlaybackMatch],
                                        subject: OnlineSourceSubject?, selected: OnlineSourceEpisode,
                                        confirmed: [OnlineSourceEpisode]) -> [OnlineSourceEpisode] {
        if confirmed.count > 1 { return confirmed }
        if let subject {
            if previous?.candidate?.subject == subject, let episodes = previous?.episodes,
               episodes.contains(selected) { return episodes }
            if let episodes = matches.first(where: { $0.subject == subject && $0.episodes.contains(selected) })?.episodes {
                return episodes
            }
        }
        return confirmed
    }

    func recordSourceStage(_ ruleID: String, stage: SourceAttemptStage, success: Bool) {
        var health = sourceHealth[ruleID] ?? SourceHealth()
        health.recordStage(stage, success: success); sourceHealth[ruleID] = health
    }

    func resolveQualityAsset(
        _ episode: OnlineSourceEpisode, rule: OnlineSourceRule, subject: OnlineSourceSubject
    ) async throws -> DirectResolvedAsset {
        try await onlineSource.resolvePlayable(episode, rule: rule, subject: subject) {
            [weak self] stage, success, probe in
            await self?.recordMediaAttempt(rule.id, stage: stage, success: success, probe: probe)
        }
    }

    private func recordMediaAttempt(_ ruleID: String, stage: SourceAttemptStage, success: Bool, probe: SourceMediaProbe?) {
        var health = sourceHealth[ruleID] ?? SourceHealth()
        health.recordStage(stage, success: success, probe: probe)
        sourceHealth[ruleID] = health
    }

    func markSourceFailure(_ ruleID: String) {
        var health = sourceHealth[ruleID] ?? SourceHealth()
        health.recordFailure()
        sourceHealth[ruleID] = health
    }

    private func updateSourceOutcome(_ outcome: SourceSearchOutcome, episodeID: String, selectionID: UUID, generation: UUID) {
        guard playbackSearchGeneration == generation, sourceSelection?.id == selectionID else { return }
        // Outcomes belong to one episode. Reusing a previous episode's "ready"
        // result would make the source menu claim a line is playable for the
        // current episode when it was never checked.
        let key = Self.sourceOutcomeKey(episodeID: episodeID, ruleID: outcome.ruleID)
        sourceSearchOutcomes[key] = outcome
        sourceSearchStates[key] = outcome.summary
        if sourceSearchStates.count > 80 {
            sourceSearchStates = Dictionary(uniqueKeysWithValues: sourceSearchStates.suffix(60).map { ($0.key, $0.value) })
        }
        if sourceSearchOutcomes.count > 80 {
            sourceSearchOutcomes = Dictionary(uniqueKeysWithValues: sourceSearchOutcomes.suffix(60).map { ($0.key, $0.value) })
        }
    }

    static func sourceOutcomeKey(episodeID: String, ruleID: String) -> String {
        episodeID + "|" + ruleID
    }

    func sourceSearchOutcome(for ruleID: String, episodeID: String) -> SourceSearchOutcome? {
        sourceSearchOutcomes[Self.sourceOutcomeKey(episodeID: episodeID, ruleID: ruleID)]
    }

    private func appendPlaybackCandidates(_ candidates: [OnlinePlaybackCandidate], selectionID: UUID, generation: UUID) {
        guard playbackSearchGeneration == generation, sourceSelection?.id == selectionID else { return }
        for candidate in candidates where !playbackCandidates.contains(where: { $0.key == candidate.key }) {
            playbackCandidates.append(candidate)
        }
        if playbackCandidates.count > 24 { playbackCandidates.removeFirst(playbackCandidates.count - 24) }
    }

    private func appendPlaybackMatches(_ matches: [OnlinePlaybackMatch], selectionID: UUID, generation: UUID) {
        guard playbackSearchGeneration == generation, sourceSelection?.id == selectionID else { return }
        playbackMatchEpisodeID = sourceSelection?.episode.id
        for match in matches {
            if let index = playbackMatches.firstIndex(where: { $0.id == match.id }) { playbackMatches[index] = match }
            else { playbackMatches.append(match) }
        }
        if playbackMatches.count > 60 { playbackMatches.removeFirst(playbackMatches.count - 60) }
    }

    /// A user-picked candidate from the current search. This is not a manual
    /// browse memory: it plays once and clears the remembered manual line, so
    /// the next episode returns to automatic selection.
    func selectPlaybackCandidate(_ candidate: OnlinePlaybackCandidate) async {
        guard let selection = sourceSelection else { return }
        automaticPlaybackBusy = true; automaticPlaybackError = nil
        defer { automaticPlaybackBusy = false }
        do {
            let asset = try await resolveQualityAsset(candidate.episode, rule: candidate.rule, subject: candidate.subject)
            try Task.checkCancellation()
            guard sourceSelection?.id == selection.id else { return }
            clearManualMemory(subjectID: selection.subject.id)
            presentDirectAsset(asset, selection: selection, source: candidate.rule,
                               sourceEpisode: candidate.episode, sourceSubject: candidate.subject,
                               provenance: .manual, rememberManual: false)
        } catch is CancellationError {
        } catch {
            automaticPlaybackError = (error as? any LocalizedError)?.errorDescription ?? "这条线路暂时无法播放"
        }
    }

    static func isEnvironmentPlaybackFailure(_ message: String) -> Bool {
        let markers = [
            "浏览器", "安全验证", "已阻止访问", "非公网", "规则版本", "规则不支持", "暂不支持",
            "不受支持", "不支持电视", "仅支持不含凭据", "跳转到了其他站点", "DNS",
        ]
        return markers.contains { message.localizedCaseInsensitiveContains($0) }
    }

    func findAlternativeRouteInPlace(after failedRoute: PlaybackRoute, startAt: Double) async throws -> PlaybackRoute? {
        guard playerRoute != nil, activePlaybackRouteID == failedRoute.id,
              let subject = playbackSubject(for: failedRoute),
              let episode = playbackEpisode(for: failedRoute) else { return nil }
        let origin = directPlaybackOrigins[failedRoute.id]
        let currentCount = origin?.recoveryCount ?? 0
        guard currentCount < 2 else { return nil }

        var excluded = origin?.excludedCandidates ?? []
        if let origin {
            if let candidate = origin.candidate {
                excluded.insert(candidate.key)
            }
            directPlaybackOrigins[failedRoute.id]?.playbackFailed = true
            episodeFailedRuleIDs[episode.id, default: []].insert(origin.rule.id)
            if let existingBinding = sourceBindings[episode.id],
               existingBinding.ruleID == origin.rule.id,
               existingBinding.episode == origin.episode {
                sourceBindings[episode.id] = nil
            }
            if let memory = manualMemories[subject.id], memory.ruleID == origin.rule.id {
                recordManualReplayMiss(memory)
            }
            if sourceAuditMatchesEpisode(episode.id) {
                let previous = episodeSourceChecks[origin.rule.id]
                episodeSourceChecks[origin.rule.id] = .init(
                    ruleID: origin.rule.id,
                    status: .failed,
                    reason: "实播失败，已自动切换备用线路",
                    probe: previous?.probe,
                    candidate: origin.candidate ?? previous?.candidate,
                    episodes: previous?.episodes ?? [origin.episode],
                    matches: previous?.matches ?? []
                )
                sourceQualityRevision &+= 1
            }
        }

        if onlineRules.isEmpty { await loadOnlineRules() }
        try Task.checkCancellation()
        let activeRules = onlineRules.filter { $0.supported && !disabledOnlineRuleIDs.contains($0.id) }
        guard !activeRules.isEmpty else { return nil }

        var chosenResult: OnlinePlaybackResult?
        if sourceAuditMatchesEpisode(episode.id) {
            let auditedCandidates = episodeSourceChecks.values
                .filter { $0.status == .ready || $0.status == .sampled }
                .sorted(by: EpisodeSourceCheck.ordered)
            for check in auditedCandidates {
                guard let candidate = check.candidate,
                      !excluded.contains(candidate.key),
                      activeRules.contains(where: { $0.id == candidate.rule.id }) else { continue }
                do {
                    let asset = try await resolveQualityAsset(candidate.episode, rule: candidate.rule, subject: candidate.subject)
                    try Task.checkCancellation()
                    chosenResult = OnlinePlaybackResult(candidate: candidate, asset: asset)
                    break
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    excluded.insert(candidate.key)
                    episodeFailedRuleIDs[episode.id, default: []].insert(candidate.rule.id)
                    episodeSourceChecks[candidate.rule.id] = .init(
                        ruleID: candidate.rule.id,
                        status: .failed,
                        reason: "备用线路解析失败",
                        probe: check.probe,
                        candidate: candidate,
                        episodes: check.episodes,
                        matches: check.matches
                    )
                    sourceQualityRevision &+= 1
                }
            }
        }

        if chosenResult == nil {
            if subject.isRealCatalog, (catalogSubjects[subject.id]?.aliases ?? subject.aliases ?? []).isEmpty {
                await refreshSubjectMetadata(subject.id)
            }
            await ensureSourceSeriesHints(for: subject)
            try Task.checkCancellation()
            let context = sourceMatchContext(for: subject, episode: episode)
            let keywordHints = preferredSourceKeywords(ruleIDs: activeRules.map(\.id), subjectID: subject.id)
            chosenResult = try await playbackCoordinator.find(
                titles: [subject.title, subject.originalTitle],
                number: episode.sort,
                rules: activeRules,
                remembered: nil,
                preferredRuleIDs: preferredOnlineRules,
                excluding: excluded,
                health: sourceHealth,
                context: context,
                keywordHints: keywordHints,
                selectionPreferences: sourceSelectionPreferences,
                onMatches: { [weak self] matches in
                    await MainActor.run {
                        guard let self else { return }
                        if self.playbackMatchEpisodeID != episode.id {
                            self.playbackMatchEpisodeID = episode.id
                            self.playbackMatches = []
                        }
                        for match in matches {
                            if let idx = self.playbackMatches.firstIndex(where: { $0.id == match.id }) {
                                self.playbackMatches[idx] = match
                            } else {
                                self.playbackMatches.append(match)
                            }
                        }
                        if self.playbackMatches.count > 60 {
                            self.playbackMatches.removeFirst(self.playbackMatches.count - 60)
                        }
                    }
                },
                onSourceOutcome: { [weak self] outcome in
                    await MainActor.run {
                        guard let self else { return }
                        let key = Self.sourceOutcomeKey(episodeID: episode.id, ruleID: outcome.ruleID)
                        self.sourceSearchOutcomes[key] = outcome
                        self.sourceSearchStates[key] = outcome.summary
                        if let keyword = outcome.matchedKeyword {
                            self.rememberSourceKeyword(keyword, ruleID: outcome.ruleID, subjectID: subject.id)
                        }
                    }
                }
            )
        }

        try Task.checkCancellation()
        guard let result = chosenResult,
              playerRoute != nil,
              activePlaybackRouteID == failedRoute.id else { return nil }

        let resumeSeconds = max(0, startAt.isFinite ? startAt : 0)
        let route = PlaybackRoute(
            episodeID: episode.id,
            subjectID: subject.id,
            subjectTitle: subject.title,
            episodeNumber: episode.number,
            episodeSort: episode.sort,
            episodeTitle: episode.title,
            sourceID: result.candidate.episode.id,
            sourceDisplayName: result.candidate.rule.name,
            startAtSeconds: resumeSeconds,
            durationSeconds: episode.durationSeconds,
            mediaURL: result.asset.url
        ).withMedia(
            userAgent: result.asset.userAgent,
            headers: result.asset.headers,
            mediaType: result.asset.mediaType,
            requiresProxy: result.asset.requiresProxy
        )
        recordPreloadedPlaylists(result.asset.preloadedPlaylists)

        noteSourceBinding(
            episodeID: episode.id,
            subjectID: subject.id,
            bgmEpisodeID: episode.bgmEpisodeId,
            bgmSort: episode.sort,
            rule: result.candidate.rule,
            sourceSubject: result.candidate.subject,
            sourceEpisode: result.candidate.episode,
            provenance: .autoRecovery,
            at: .now
        )
        directPlaybackOrigins[route.id] = .init(
            rule: result.candidate.rule,
            episode: result.candidate.episode,
            candidate: result.candidate,
            excludedCandidates: excluded,
            recoveryCount: currentCount + 1
        )
        return route
    }

    func recoverDirectPlayback(_ route: PlaybackRoute, manual: Bool = false, startAt: Double? = nil, failed: Bool = false) {
        guard playerRoute != nil, activePlaybackRouteID == route.id, let subject = subject(id: route.subjectID), let episode = episode(id: route.episodeID) else { return }
        let origin = directPlaybackOrigins[route.id]
        var excluded = origin?.excludedCandidates ?? []
        if let candidate = origin?.candidate { excluded.insert(candidate.key) }
        var selection = DirectSourceSelection(subject: subject, episode: episode, startAt: startAt ?? 0,
            autoStart: !manual, excludedCandidates: excluded, recoveryCount: (origin?.recoveryCount ?? 0) + 1)
        selection.previousSourceID = route.sourceID
        pendingSourceSelection = selection
    }
    func nextDirectEpisode(after route: PlaybackRoute) -> Episode? {
        guard let subject = subject(id: route.subjectID) else { return nil }
        return episodes(for: subject).filter { $0.sort > (episode(id: route.episodeID)?.sort ?? Double(route.episodeNumber)) }.min { $0.sort < $1.sort }
    }
    func nextAutoPlayEpisode(after route: PlaybackRoute) -> Episode? {
        guard let subject = subject(id: route.subjectID), let current = episode(id: route.episodeID),
              current.number > 0, current.number < Int.max else { return nil }
        return episodes(for: subject).first {
            $0.number == current.number + 1 && abs($0.sort - current.sort - 1) < 0.001
                && (subject.isRealCatalog ? $0.airDate.map { $0 <= .now } ?? true : $0.availability == .available)
        }
    }

    /// Saves only the TMDB token. The dandanplay credentials are read from the
    /// current configuration and written back unchanged, so updating one
    /// service can never blank another one.
    func saveTMDBToken(_ input: String) throws {
        var updated = serviceCredentials
        let token = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.isEmpty {
            guard updated.hasTMDB else { throw DirectServiceError("请填写 TMDB Read Access Token。") }
            return
        }
        guard token.count <= 4_096, token.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            throw DirectServiceError("TMDB Token 不能包含空格，请粘贴原文。")
        }
        updated.tmdb = token
        try applyServiceCredentials(updated)
    }

    /// Saves or clears the optional self-hosted TMDB relay host and access key.
    /// An empty host clears both host and key and returns to official direct TMDB.
    /// Passing an empty key while setting a host keeps the previously stored key.
    func saveTMDBRelay(host inputHost: String, accessKey inputKey: String) throws {
        let trimmedHost = inputHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = inputKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var updated = serviceCredentials
        if trimmedHost.isEmpty {
            tmdbRelayHost = ""
            updated.tmdbRelayKey = ""
            try applyServiceCredentials(updated)
            return
        }
        guard let normalizedHost = TMDBImageRoute.normalizedRelayHost(trimmedHost) else {
            throw DirectServiceError("TMDB 加速域名无效：需要可解析的 HTTPS 域名，不能带端口、路径或 IP。")
        }
        if !trimmedKey.isEmpty {
            guard trimmedKey.count <= 512,
                  trimmedKey.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
                throw DirectServiceError("TMDB 加速口令不能包含空格。")
            }
            updated.tmdbRelayKey = trimmedKey
        }
        tmdbRelayHost = normalizedHost
        try applyServiceCredentials(updated)
    }

    func rebuildDirectTMDB() {
        let overrideHost = TMDBImageRoute.normalizedRelayHost(tmdbRelayHost)
        let overrideKey = serviceCredentials.tmdbRelayKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveOverrideKey = (overrideHost != nil && !overrideKey.isEmpty) ? overrideKey : nil

        if serviceCredentials.hasTMDB {
            TMDBImageRoute.configureRelay(host: overrideHost, accessKey: effectiveOverrideKey)
            directTMDB = DirectTMDBClient(
                token: serviceCredentials.tmdb,
                apiHost: overrideHost,
                relayKey: effectiveOverrideKey
            )
        } else if let builtInHost = activeBuiltInConfig.tmdbRelayHost {
            let activeHost = overrideHost ?? builtInHost
            let activeKey = overrideHost != nil ? effectiveOverrideKey : activeBuiltInConfig.tmdbRelayKey
            TMDBImageRoute.configureRelay(host: activeHost, accessKey: activeKey)
            directTMDB = DirectTMDBClient(
                token: "",
                apiHost: activeHost,
                relayKey: activeKey
            )
        } else {
            TMDBImageRoute.configureRelay(host: overrideHost, accessKey: effectiveOverrideKey)
            directTMDB = nil
        }

        // Studio/person wordmarks resolve through the same TMDB client (including
        // harvested TV networks & production_companies) with a low-frequency
        // Wikidata P154 / Wikimedia Commons transparent PNG fallback.
        if let directTMDB {
            let wikidata = WikidataStudioLogoClient.shared
            studioLogoResolver = StudioLogoResolver(
                defaults: defaults,
                harvestedLookup: { queries in
                    await directTMDB.harvestedCompany(matching: queries)
                },
                wikidataFallback: { queries in
                    await wikidata.resolveLogo(queries: queries)
                },
                search: { query in
                    try await directTMDB.searchCompanies(query: query)
                }
            )
        } else {
            studioLogoResolver = nil
        }
    }

    func rebuildDirectDanmaku() {
        if serviceCredentials.hasDanmaku {
            directDanmaku = DirectDanmakuClient(
                appID: serviceCredentials.dandanID,
                secret: serviceCredentials.dandanSecret,
                cache: .shared
            )
        } else if let builtInHost = activeBuiltInConfig.danmakuRelayHost {
            directDanmaku = DirectDanmakuClient(
                relayHost: builtInHost,
                relayKey: activeBuiltInConfig.danmakuRelayKey,
                cache: .shared
            )
        } else {
            directDanmaku = nil
        }
    }

    /// Saves only the dandanplay AppId/AppSecret. An empty field keeps the
    /// stored value; a first configuration needs both, and TMDB is untouched.
    func saveDanmakuCredentials(appID: String, secret: String) throws {
        var updated = serviceCredentials
        let id = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !id.isEmpty { updated.dandanID = id }
        if !value.isEmpty { updated.dandanSecret = value }
        guard updated.dandanID.isEmpty == updated.dandanSecret.isEmpty else {
            throw DirectServiceError("弹弹play AppId 与 AppSecret 需要同时配置。")
        }
        guard updated.hasDanmaku else { throw DirectServiceError("请填写弹弹play AppId 与 AppSecret。") }
        try applyServiceCredentials(updated)
    }

    func clearTMDBCredentials() throws {
        var updated = serviceCredentials
        updated.tmdb = ""
        // “恢复内置” must not leave a custom relay behind; otherwise the
        // built-in token would still be routed through the old host.
        updated.tmdbRelayKey = ""
        tmdbRelayHost = ""
        try applyServiceCredentials(updated)
    }

    func clearDanmakuCredentials() throws {
        var updated = serviceCredentials
        updated.dandanID = ""
        updated.dandanSecret = ""
        try applyServiceCredentials(updated)
    }

    private func applyServiceCredentials(_ updated: TVServiceCredentials) throws {
        try environment.credentialStore.save(JSONEncoder().encode(updated), name: "services")
        serviceCredentials = updated
        rebuildDirectTMDB()
        rebuildDirectDanmaku()
        discoveryPortraitAttemptedIDs = []
        preparingDiscoveryPortraitIDs = []
        serviceConfigurationRevision += 1
        // Any check that is still in flight belongs to the previous revision.
        serviceChecks.invalidate()
    }

    var tmdbConfigurationState: ServiceConfigurationState {
        if serviceCredentials.hasTMDB { return .saved }
        if activeBuiltInConfig.hasBuiltInTMDB { return .builtIn }
        return .notConfigured
    }

    var danmakuConfigurationState: ServiceConfigurationState {
        if serviceCredentials.hasDanmaku { return .saved }
        if activeBuiltInConfig.hasBuiltInDanmaku { return .builtIn }
        return .notConfigured
    }
    /// Loads cached rules from configured source subscriptions and refreshes
    /// freshly seeded or stale subscriptions in the background.
    func loadOnlineRules() async {
        guard !usesFixtures else { return }
        if onlineRules.isEmpty { installMaintainedSources() }
        await refreshPendingOrStaleSubscriptionsIfNeeded()
    }
    func presentDirectAsset(
        _ asset: DirectResolvedAsset,
        selection: DirectSourceSelection,
        source: OnlineSourceRule,
        sourceEpisode: OnlineSourceEpisode,
        sourceSubject: OnlineSourceSubject,
        provenance: DirectSourceProvenance = .auto,
        rememberManual: Bool = false,
        manualEpisodes: [OnlineSourceEpisode] = [],
        sourceChoiceDate: Date? = nil
    ) {
        guard sourceSelection?.id == selection.id, asset.mediaID == sourceEpisode.id, sourceSubject.sourceID == source.id else { return }
        let episode = selection.episode
        // The stable Bangumi episode owns progress; CDN URLs never become episode identities.
        let requested = selection.startAt ?? savedResumeSeconds(for: episode)
        let resume: Double
        switch selection.resumePolicy {
        case .never:
            resume = 0
        case .always:
            resume = max(0, requested)
        case .automatic:
            // Entering an episode resumes the episode's saved position even
            // when the automatic selector found a different line. A mid-playback
            // source switch carries an explicit start (0 or "keep position"), so
            // it is not affected by this rule. The player clamps to the media
            // that actually loads and starts from zero when the position is
            // past that media's end.
            if selection.startAt == 0 {
                resume = 0
            } else {
                resume = max(0, requested)
            }
        }
        pendingResolvedRoute = PlaybackRoute(episodeID: episode.id, subjectID: selection.subject.id, subjectTitle: selection.subject.title,
            episodeNumber: episode.number, episodeSort: episode.sort, episodeTitle: episode.title, sourceID: sourceEpisode.id, sourceDisplayName: source.name,
            startAtSeconds: resume, durationSeconds: episode.durationSeconds, mediaURL: asset.url)
        pendingResolvedRoute?.mediaUserAgent = asset.userAgent
        pendingResolvedRoute?.mediaHeaders = asset.headers
        pendingResolvedRoute?.mediaType = asset.mediaType
        pendingResolvedRoute?.requiresMediaProxy = asset.requiresProxy
        recordPreloadedPlaylists(asset.preloadedPlaylists)
        // Restoring a memory is evidence of the original choice, not a new
        // one. Keep its timestamp so a genuinely newer pick from another device
        // still wins the cross-device merge.
        let choiceDate: Date
        if provenance == .memoryRestore {
            choiceDate = sourceChoiceDate
                ?? sourceBindings[episode.id]?.updatedAt
                ?? subjectSourceBindings[selection.subject.id]?.updatedAt
                ?? progress(for: episode.id)?.updatedAt
                ?? .distantPast
        } else {
            choiceDate = sourceChoiceDate ?? .now
        }
        noteSourceBinding(
            episodeID: episode.id,
            subjectID: selection.subject.id,
            bgmEpisodeID: episode.bgmEpisodeId,
            bgmSort: episode.sort,
            rule: source,
            sourceSubject: sourceSubject,
            sourceEpisode: sourceEpisode,
            provenance: provenance,
            at: choiceDate
        )
        if provenance == .manual, rememberManual,
           let memory = ManualSourceMemory.make(subjectID: selection.subject.id, rule: source, subject: sourceSubject,
                                                episodes: manualEpisodes, selected: sourceEpisode, playedAsSort: episode.sort,
                                                now: choiceDate) {
            manualMemories[selection.subject.id] = memory
            markManualMemoryDirty(subjectID: selection.subject.id)
        }
        if provenance == .manual, !rememberManual {
            manualMemories[selection.subject.id] = nil
            markPreferenceDeleted(kind: .manualMemory, recordKey: selection.subject.id)
            schedulePreferenceSync(reason: .mutation)
        }
        if let id = pendingResolvedRoute?.id {
            directPlaybackOrigins[id] = .init(rule: source, episode: sourceEpisode,
                candidate: .init(rule: source, subject: sourceSubject, episode: sourceEpisode),
                excludedCandidates: selection.excludedCandidates, recoveryCount: selection.recoveryCount)
        }
        sourceSelection = nil
    }

    /// Resolve one explicitly picked source for the current episode without
    /// leaving the player. Used by the in-player glass source popover and the
    /// lean manual source list. Unlike the automatic pipeline this does not
    /// touch `sourceSelection`.
    func resolveInlineSource(
        selection: DirectSourceSelection,
        rule: OnlineSourceRule,
        startAt: Double,
        subject: OnlineSourceSubject,
        sourceEpisode: OnlineSourceEpisode,
        confirmedEpisodes: [OnlineSourceEpisode],
        deferSelection: Bool = false
    ) async throws -> PlaybackRoute {
        guard rule.supported, isOnlineRuleEnabled(rule.id),
              subject.sourceID == rule.id,
              confirmedEpisodes.contains(sourceEpisode) else {
            throw DirectServiceError("所选线路已变化，请重新核对作品与剧集。")
        }
        let asset = try await resolveQualityAsset(sourceEpisode, rule: rule, subject: subject)
        try Task.checkCancellation()
        return makeInlineSourceRoute(asset: asset, selection: selection,
            candidate: .init(rule: rule, subject: subject, episode: sourceEpisode),
            confirmedEpisodes: confirmedEpisodes, startAt: startAt, deferSelection: deferSelection)
    }

    func makeInlineSourceRoute(
        asset: DirectResolvedAsset,
        selection: DirectSourceSelection,
        candidate: OnlinePlaybackCandidate,
        confirmedEpisodes: [OnlineSourceEpisode],
        startAt: Double,
        deferSelection: Bool
    ) -> PlaybackRoute {
        let rule = candidate.rule
        let subject = candidate.subject
        let sourceEpisode = candidate.episode
        let route = PlaybackRoute(
            episodeID: selection.episode.id,
            subjectID: selection.subject.id,
            subjectTitle: selection.subject.title,
            episodeNumber: selection.episode.number,
            episodeSort: selection.episode.sort,
            episodeTitle: selection.episode.title,
            sourceID: sourceEpisode.id,
            sourceDisplayName: rule.name,
            startAtSeconds: max(0, startAt),
            durationSeconds: selection.episode.durationSeconds,
            mediaURL: asset.url
        ).withMedia(
            userAgent: asset.userAgent,
            headers: asset.headers,
            mediaType: asset.mediaType,
            requiresProxy: asset.requiresProxy
        )
        recordPreloadedPlaylists(asset.preloadedPlaylists)

        directPlaybackOrigins[route.id] = .init(
            rule: rule, episode: sourceEpisode,
            candidate: .init(rule: rule, subject: subject, episode: sourceEpisode),
            excludedCandidates: selection.excludedCandidates,
            recoveryCount: selection.recoveryCount,
            uncommittedSelection: (selection.episode, confirmedEpisodes)
        )
        if !deferSelection { commitInlineSourceSelection(route) }
        if sourceAuditMatchesEpisode(selection.episode.id) {
            let existing = episodeSourceChecks[rule.id]
            let sameResource = existing?.candidate?.subject == subject && existing?.candidate?.episode == sourceEpisode
            let keptEpisodes = retainedSourceEpisodes(existing, matches: existing?.matches ?? [],
                subject: subject, selected: sourceEpisode, confirmed: confirmedEpisodes)
            let status: EpisodeSourceStatus = sameResource && (existing?.status == .played || existing?.status == .ready)
                ? (existing?.status ?? .sampled) : .sampled
            episodeSourceChecks[rule.id] = .init(
                ruleID: rule.id,
                status: status,
                probe: sameResource ? (existing?.probe ?? asset.probe) : asset.probe,
                candidate: .init(rule: rule, subject: subject, episode: sourceEpisode),
                episodes: keptEpisodes,
                matches: existing?.matches ?? []
            )
            sourceQualityRevision &+= 1
        }
        return route
    }

    func commitInlineSourceSelection(_ route: PlaybackRoute) {
        guard var origin = directPlaybackOrigins[route.id],
              let candidate = origin.candidate, let selection = origin.uncommittedSelection else { return }
        let sort = selection.episode.sort
        let confirmed = selection.confirmed
        let choiceDate = Date.now
        noteSourceBinding(
            episodeID: route.episodeID,
            subjectID: route.subjectID,
            bgmEpisodeID: selection.episode.bgmEpisodeId,
            bgmSort: sort,
            rule: origin.rule,
            sourceSubject: candidate.subject,
            sourceEpisode: origin.episode,
            provenance: .manual,
            at: choiceDate
        )
        let memory = manualMemories[route.subjectID]
        let preserveSeries = confirmed.count <= 1 && memory?.ruleID == origin.rule.id
            && memory?.subject.url == candidate.subject.url
        if !preserveSeries,
           let memory = ManualSourceMemory.make(subjectID: route.subjectID, rule: origin.rule,
                subject: candidate.subject, episodes: confirmed, selected: origin.episode,
                playedAsSort: sort, now: choiceDate) {
            manualMemories[route.subjectID] = memory
            markManualMemoryDirty(subjectID: route.subjectID)
            scheduleDebouncedPreferenceSync()
        }
        origin.uncommittedSelection = nil
        directPlaybackOrigins[route.id] = origin
    }


    /// Resolve the next episode without leaving the player. Prefer an exact
    /// remembered binding for that Bangumi episode, then replay the subject's
    /// manual line at the target sort. Returns nil when neither is usable, so
    /// the caller can fall back to the existing preparation cover.
    func resolveNextEpisodeInPlace(subject: Subject, episode: Episode, from currentEpisode: Episode) async throws -> PlaybackRoute? {
        let resume = savedResumeSeconds(for: episode)
        if let binding = sourceBindings[episode.id],
           binding.bgmEpisodeID == episode.bgmEpisodeId,
           let rule = onlineRules.first(where: { $0.id == binding.ruleID && $0.supported }) {
            let selection = DirectSourceSelection(subject: subject, episode: episode, startAt: resume)
            return try await resolveInlineSource(
                selection: selection, rule: rule, startAt: resume,
                subject: binding.subject, sourceEpisode: binding.episode,
                confirmedEpisodes: [binding.episode]
            )
        }
        if let currentBinding = sourceBindings[currentEpisode.id],
           let rule = onlineRules.first(where: { $0.id == currentBinding.ruleID && $0.supported }),
           let list = try? await onlineSource.episodes(currentBinding.subject, rule: rule),
           let memory = ManualSourceMemory.make(
               subjectID: subject.id, rule: rule, subject: currentBinding.subject,
               episodes: list, selected: currentBinding.episode,
               playedAsSort: currentEpisode.sort
           ) {
            let replay = try await playbackCoordinator.replayManual(
                memory, targetSort: episode.sort, rules: [rule], ignoreCooldown: true
            )
            if case let .hit(result, updated) = replay {
                let selection = DirectSourceSelection(subject: subject, episode: episode, startAt: resume)
                let route = makeInlineSourceRoute(
                    asset: result.asset,
                    selection: selection,
                    candidate: result.candidate,
                    confirmedEpisodes: [result.candidate.episode],
                    startAt: resume,
                    deferSelection: false
                )
                manualMemories[subject.id] = updated
                return route
            }
        }

        guard let memory = manualMemories[subject.id] else { return nil }
        let activeRules = onlineRules.filter { $0.supported && !disabledOnlineRuleIDs.contains($0.id) }
        guard !activeRules.isEmpty else { return nil }
        let replay = try await playbackCoordinator.replayManual(
            memory, targetSort: episode.sort, rules: activeRules
        )
        guard case let .hit(result, updated) = replay else { return nil }
        let selection = DirectSourceSelection(subject: subject, episode: episode, startAt: resume)
        let route = makeInlineSourceRoute(
            asset: result.asset,
            selection: selection,
            candidate: result.candidate,
            confirmedEpisodes: [result.candidate.episode],
            startAt: resume,
            deferSelection: false
        )
        manualMemories[subject.id] = updated
        return route
    }

    func reuseSourceBinding(_ selection: DirectSourceSelection) async throws {
        guard let binding = sourceBindings[selection.episode.id], binding.bgmEpisodeID == selection.episode.bgmEpisodeId,
              let rule = onlineRules.first(where: { $0.id == binding.ruleID && $0.supported }) else { throw DirectServiceError("已保存的线路不再兼容，请重新选择。") }
        let list = try await onlineSource.episodes(binding.subject, rule: rule)
        guard let episode = list.first(where: { $0 == binding.episode }) else {
            throw DirectServiceError("片源章节已变化，请重新核对映射。")
        }
        let asset = try await resolveQualityAsset(episode, rule: rule, subject: binding.subject)
        try Task.checkCancellation()
        presentDirectAsset(asset, selection: selection, source: rule, sourceEpisode: episode,
                           sourceSubject: binding.subject, provenance: .manual,
                           rememberManual: rememberManualSelection, manualEpisodes: list)
    }

    /// Re-apply the remembered manual line for the current selection.
    /// Returns `false` when there is no usable memory; callers keep the current playback.
    @discardableResult
    func restoreManualMemory(_ selection: DirectSourceSelection) async throws -> Bool {
        guard let memory = manualMemories[selection.subject.id] else { return false }
        let activeRules = onlineRules.filter { $0.supported && !disabledOnlineRuleIDs.contains($0.id) }
        let replay = try await playbackCoordinator.replayManual(
            memory, targetSort: selection.episode.sort, rules: activeRules,
            excluding: selection.excludedCandidates, ignoreCooldown: true
        )
        guard case let .hit(result, updated) = replay else {
            if case let .miss(miss) = replay {
                if miss.invalidatesMemory {
                    clearManualMemory(subjectID: selection.subject.id)
                } else if miss.countsAsFailure {
                    recordManualReplayMiss(memory)
                    markSourceFailure(memory.ruleID)
                } else if let seconds = miss.cooldownSeconds {
                    deferManualMemory(memory, seconds: seconds)
                }
                throw DirectServiceError(miss.reason)
            }
            return false
        }
        try Task.checkCancellation()
        presentDirectAsset(result.asset, selection: selection, source: result.candidate.rule,
                           sourceEpisode: result.candidate.episode, sourceSubject: result.candidate.subject,
                           provenance: .memoryRestore, sourceChoiceDate: memory.updatedAt)
        commitManualMemory(updated, expected: memory)
        return true
    }

    /// Only write a replay result if the user did not replace the memory while
    /// the episode page was loading.
    func commitManualMemory(_ updated: ManualSourceMemory, expected: ManualSourceMemory) {
        guard manualMemories[updated.subjectID]?.revision == expected.revision else { return }
        manualMemories[updated.subjectID] = updated
    }

    func recordManualReplayMiss(_ memory: ManualSourceMemory) {
        guard manualMemories[memory.subjectID]?.revision == memory.revision else { return }
        let failures = memory.consecutiveFailures + 1
        manualMemories[memory.subjectID] = ManualSourceMemory(
            subjectID: memory.subjectID,
            ruleID: memory.ruleID,
            ruleHost: memory.ruleHost,
            ruleName: memory.ruleName,
            subject: memory.subject,
            channelIndex: memory.channelIndex,
            channelName: memory.channelName,
            episodeIndex: memory.episodeIndex,
            playedAsSort: memory.playedAsSort,
            updatedAt: memory.updatedAt,
            choiceAt: memory.choiceAt,
            consecutiveFailures: failures,
            unavailableUntil: failures >= 2 ? Date().addingTimeInterval(600) : memory.unavailableUntil,
            revision: memory.revision + 1
        )
    }

    func deferManualMemory(_ memory: ManualSourceMemory, seconds: TimeInterval) {
        guard manualMemories[memory.subjectID]?.revision == memory.revision else { return }
        manualMemories[memory.subjectID] = ManualSourceMemory(
            subjectID: memory.subjectID,
            ruleID: memory.ruleID,
            ruleHost: memory.ruleHost,
            ruleName: memory.ruleName,
            subject: memory.subject,
            channelIndex: memory.channelIndex,
            channelName: memory.channelName,
            episodeIndex: memory.episodeIndex,
            playedAsSort: memory.playedAsSort,
            updatedAt: memory.updatedAt,
            choiceAt: memory.choiceAt,
            consecutiveFailures: memory.consecutiveFailures,
            unavailableUntil: Date().addingTimeInterval(seconds),
            revision: memory.revision + 1
        )
    }

    func clearManualMemory(subjectID: String) {
        manualMemories[subjectID] = nil
        markPreferenceDeleted(kind: .manualMemory, recordKey: subjectID)
        schedulePreferenceSync(reason: .mutation)
    }
    func refreshDirectMedia(_ route: PlaybackRoute) async throws -> URL {
        guard let mediaURL = try await refreshDirectMediaRoute(route).mediaURL else {
            throw DirectServiceError("未能获取有效播放地址。")
        }
        return mediaURL
    }

    func refreshDirectMediaRoute(_ route: PlaybackRoute) async throws -> PlaybackRoute {
        // The full-screen cover keeps the route that opened the player.
        // In-place episode and source changes only update the active session,
        // so a retry must follow that session instead of the cover id.
        guard playerRoute != nil, activePlaybackRouteID == route.id else { throw CancellationError() }
        guard let origin = directPlaybackOrigins[route.id], let subject = origin.candidate?.subject else {
            throw DirectServiceError("请返回后重新选择本集线路。")
        }
        let asset = try await resolveQualityAsset(origin.episode, rule: origin.rule, subject: subject)
        try Task.checkCancellation()
        guard playerRoute != nil, activePlaybackRouteID == route.id else { throw CancellationError() }
        recordPreloadedPlaylists(asset.preloadedPlaylists)
        return PlaybackRoute(
            id: route.id,
            episodeID: route.episodeID,
            subjectID: route.subjectID,
            subjectTitle: route.subjectTitle,
            episodeNumber: route.episodeNumber,
            episodeTitle: route.episodeTitle,
            sourceID: route.sourceID,
            sourceDisplayName: route.sourceDisplayName,
            startAtSeconds: route.startAtSeconds,
            durationSeconds: route.durationSeconds,
            mediaURL: asset.url
        ).withMedia(
            userAgent: asset.userAgent,
            headers: asset.headers,
            mediaType: asset.mediaType,
            requiresProxy: asset.requiresProxy
        )
    }
    func searchRealDanmaku(_ episode: Episode, query: String? = nil, autoConfirm: Bool = false) async {
        guard let client = directDanmaku else {
            // Credentials are the one condition the user can act on, so it must
            // not be claimed for anything else: a missing catalog entry used to
            // surface as "尚未配置" even when the Keychain already had them.
            danmakuLoading.remove(episode.id)
            danmakuErrors[episode.id] = "弹幕服务尚未配置，请先在设置中填写弹弹play凭据。"
            danmakuRevision &+= 1
            return
        }
        guard let subject = subject(id: episode.subjectID),
              subject.isRealCatalog || subject.id.hasPrefix("local-") else {
            danmakuLoading.remove(episode.id)
            danmakuErrors[episode.id] = "作品资料尚未加载，稍后会重新匹配弹幕"
            danmakuRevision &+= 1
            return
        }
        let isLocalVideo = subject.id.hasPrefix("local-")
        let revision = UUID(); danmakuRequests[episode.id] = revision
        danmakuLoading.insert(episode.id)
        danmakuErrors[episode.id] = nil
        danmakuRevision &+= 1
        var handedToLoad = false
        defer {
            if !handedToLoad, danmakuRequests[episode.id] == revision {
                danmakuLoading.remove(episode.id)
                danmakuRevision &+= 1
            }
        }
        let preferredBinding = subjectTrackPreferences[subject.id]?.danmakuBinding
        let context = DanmakuMatchContext(
            source: sourceMatchContext(for: subject, episode: episode),
            preferredBinding: preferredBinding
        )
        let trimmedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            var candidates: [DirectDanmakuCandidate]
            if let trimmedQuery, !trimmedQuery.isEmpty {
                candidates = try await client.searchCandidates(title: trimmedQuery, episodeNumbers: context.episodeNumbers)
            } else if isLocalVideo {
                candidates = try await client.searchCandidates(title: subject.title, episodeNumbers: context.episodeNumbers)
            } else {
                let lookup = danmakuLookup(for: subject, episode: episode, context: context)
                if let lookupClient = client as? any DirectDanmakuLookupProviding {
                    candidates = try await lookupClient.candidates(for: lookup)
                } else {
                    // Test seams that only implement the older protocol keep
                    // working; the live client uses the richer lookup above.
                    candidates = try await client.candidates(subjectID: subject.bgmSubjectId, title: subject.title,
                                                              episodeNumbers: context.episodeNumbers)
                    if candidates.isEmpty {
                        var seenIDs = Set(candidates.map(\.id))
                        for name in lookup.searchNames.dropFirst().prefix(2) {
                            try Task.checkCancellation()
                            let more = try await client.searchCandidates(title: name, episodeNumbers: context.episodeNumbers)
                            candidates.append(contentsOf: more.filter { seenIDs.insert($0.id).inserted })
                        }
                    }
                }
            }
            try Task.checkCancellation(); guard danmakuRequests[episode.id] == revision else { return }
            let matcher = DanmakuMatcher(context: context)
            let verdicts = matcher.rank(candidates)
            realDanmakuCandidates[episode.id] = verdicts.map { verdict in
                .init(
                    id: verdict.candidate.id,
                    danmakuEpisodeID: verdict.candidate.id,
                    title: verdict.candidate.animeTitle + " · " + verdict.candidate.episodeTitle,
                    detail: "弹弹play · " + verdict.reason,
                    isRecommended: verdict.isRecommended,
                    confidence: verdict.confidence,
                    animeID: verdict.candidate.animeID,
                    animeTitle: verdict.candidate.animeTitle,
                    parsedEpisodeNumber: DanmakuEpisodeNumber.parse(
                        number: verdict.candidate.episodeNumber,
                        title: verdict.candidate.episodeTitle
                    ),
                    coordinateSystem: verdict.candidate.coordinateSystem
                )
            }
            danmakuErrors[episode.id] = verdicts.isEmpty ? "没有找到相符章节，可换用作品原名搜索。" : nil

            let allowAutoConfirm = autoConfirm && (trimmedQuery == nil || isLocalVideo)
            // An explicit refresh must also retry the episode's existing
            // confirmed mapping. Otherwise a transient comment failure would
            // leave the menu showing "正在读取弹幕" forever because the
            // candidate search succeeded but the timeline was never refetched.
            if allowAutoConfirm,
               let mapping = mapping(for: episode.id), mapping.confirmed {
                handedToLoad = true
                await loadRealDanmaku(episode)
                return
            }

            guard allowAutoConfirm, mapping(for: episode.id) == nil,
                  let best = matcher.autoMatch(verdicts) ?? (isLocalVideo ? verdicts.first(where: { $0.confidence != .conflict }) : nil) else { return }
            let nextRevision = (danmakuMappings[episode.id]?.revision ?? 0) + 1
            danmakuMappings[episode.id] = DanmakuMapping(
                episodeID: episode.id,
                danmakuEpisodeID: best.candidate.id,
                title: best.candidate.animeTitle + " · " + best.candidate.episodeTitle,
                revision: nextRevision,
                confirmed: true,
                provenance: best.candidate.source == .bangumiMapping
                    ? "自动确认 · Bangumi条目映射"
                    : "自动确认 · 标题与集号确定"
            )
            danmakuRevision &+= 1
            handedToLoad = true
            await loadRealDanmaku(episode)
        } catch is CancellationError { } catch {
            guard danmakuRequests[episode.id] == revision else { return }
            danmakuErrors[episode.id] = (error as? any LocalizedError)?.errorDescription ?? "弹幕搜索暂时失败"
        }
    }

    func loadRealDanmaku(_ episode: Episode) async {
        guard usesRealDanmaku(for: episode) else { return }
        guard danmakuPreferences.enabled else {
            danmakuLoading.remove(episode.id)
            danmakuRevision &+= 1
            return
        }
        guard let dandanClient = directDanmaku else {
            // A persisted mapping can outlive the Keychain credentials. Do not
            // leave the menu on "正在读取弹幕" forever in that state.
            realTimelines[episode.id] = nil
            danmakuTimelineRevisions[episode.id] = nil
            danmakuLoading.remove(episode.id)
            danmakuErrors[episode.id] = "弹幕服务尚未配置，请先在设置中填写弹弹play凭据。"
            danmakuRevision &+= 1
            return
        }

        guard let confirmedMapping = mapping(for: episode.id), confirmedMapping.confirmed else {
            await searchRealDanmaku(episode, autoConfirm: true)
            return
        }

        let targetRevision = confirmedMapping.revision
        // A refresh of the same mapping may keep the current comments on
        // screen; changing the mapping must clear them immediately so a failed
        // new load cannot leave another episode's danmaku visible.
        let keepsTimeline = danmakuTimelineRevisions[episode.id] == targetRevision
            && realTimelines[episode.id] != nil
        if !keepsTimeline {
            realTimelines[episode.id] = nil
            danmakuTimelineRevisions[episode.id] = nil
        }
        danmakuErrors[episode.id] = nil
        danmakuLoading.insert(episode.id)
        danmakuRevision &+= 1
        let revision = UUID(); danmakuRequests[episode.id] = revision
        let conversion = danmakuPreferences.normalized().textConversion
        for attempt in 1...2 {
            do {
                try Task.checkCancellation()
                let comments: [DirectDanmakuComment]
                if let converter = dandanClient as? any DirectDanmakuTextConversionProviding {
                    comments = try await converter.comments(episodeID: confirmedMapping.danmakuEpisodeID, chConvert: conversion.chConvert)
                } else {
                    comments = try await dandanClient.comments(episodeID: confirmedMapping.danmakuEpisodeID)
                }
                try Task.checkCancellation()
                guard danmakuRequests[episode.id] == revision,
                      self.mapping(for: episode.id)?.revision == targetRevision else { return }

                let revisionTag = "dandan:\(confirmedMapping.danmakuEpisodeID):\(targetRevision):ch\(conversion.chConvert)"
                let timeline = try await Self.buildDanmakuTimeline(
                    comments,
                    revision: revisionTag,
                    sourceConversion: conversion
                )
                try Task.checkCancellation()
                guard danmakuRequests[episode.id] == revision,
                      self.mapping(for: episode.id)?.revision == targetRevision else { return }
                if realTimelines.count >= 3, let old = realTimelines.keys.first(where: { $0 != episode.id }) {
                    realTimelines[old] = nil
                    danmakuTimelineRevisions[old] = nil
                }
                realTimelines[episode.id] = timeline
                danmakuTimelineRevisions[episode.id] = targetRevision
                fulfillPlayerDanmakuEnable(for: episode)
                danmakuLoading.remove(episode.id)
                danmakuErrors[episode.id] = timeline.items.isEmpty ? "这集暂时没有弹幕" : nil
                danmakuRevision &+= 1
                return
            } catch is CancellationError {
                if danmakuRequests[episode.id] == revision {
                    danmakuLoading.remove(episode.id)
                    danmakuRevision &+= 1
                }
                return
            } catch {
                guard danmakuRequests[episode.id] == revision else { return }
                if attempt == 1, Self.danmakuFailureIsTransient(error) {
                    try? await Task.sleep(for: .milliseconds(1_200))
                    guard danmakuRequests[episode.id] == revision else { return }
                    continue
                }
                if !keepsTimeline {
                    realTimelines[episode.id] = nil
                    danmakuTimelineRevisions[episode.id] = nil
                }
                danmakuLoading.remove(episode.id)
                danmakuErrors[episode.id] = (error as? any LocalizedError)?.errorDescription ?? "弹幕暂时不可用，视频可以继续播放"
                danmakuRevision &+= 1
                return
            }
        }
    }

    /// Quota and authorization failures would fail the same way on a retry and
    /// only spend another request, so they are surfaced immediately.
    static func danmakuFailureIsTransient(_ error: any Error) -> Bool {
        guard let service = error as? DirectServiceError, let status = service.status else { return true }
        return !(status == 401 || status == 403 || status == 429)
    }

    private func danmakuLookup(for subject: Subject, episode: Episode, context: DanmakuMatchContext) -> DirectDanmakuLookup {
        var seen = Set<String>()
        let aliases = ([subject.originalTitle, subject.title] + (subject.aliases ?? []) + (catalogSubjects[subject.id]?.aliases ?? []))
            .compactMap { raw -> String? in
                let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty, seen.insert(value.lowercased()).inserted else { return nil }
                return value
            }
        var seasonTuple: (year: Int, month: Int)?
        if subject.year > 1950 {
            let s = subject.season.lowercased()
            let month = s.contains("冬") || s.contains("1月") ? 1
                : (s.contains("春") || s.contains("4月") ? 4
                : (s.contains("夏") || s.contains("7月") ? 7
                : (s.contains("秋") || s.contains("10月") ? 10 : 0)))
            if month > 0 { seasonTuple = (subject.year, month) }
        }
        var episodeTitles: [String] = []
        let primaryEpTitle = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !primaryEpTitle.isEmpty { episodeTitles.append(primaryEpTitle) }
        if episode.bgmEpisodeId > 0,
           let tmdbTitle = tmdbEpisodeTitlesBySubject[subject.id]?[episode.bgmEpisodeId]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !tmdbTitle.isEmpty,
           !episodeTitles.contains(tmdbTitle) {
            episodeTitles.append(tmdbTitle)
        }
        return DirectDanmakuLookup(
            subjectID: subject.bgmSubjectId,
            title: subject.title,
            aliases: aliases,
            episodeNumbers: context.episodeNumbers,
            episodeTitles: episodeTitles,
            splitSeason: context.source.isContinuationSeason || context.source.splitSeason,
            seasonNumber: context.source.sort,
            partEpisodeCount: context.source.seasonSpan?.expectedSeasonCount ?? context.source.totalEpisodes,
            seasonStart: seasonTuple,
            seasonSpan: context.source.seasonSpan,
            preferredBinding: context.preferredBinding
        )
    }
}
