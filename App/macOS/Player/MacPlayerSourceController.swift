#if os(macOS)
import Foundation
import Observation
import DokiCore
import DokiAppCore

/// State controller for the right-side macOS player source switching drawer.
/// Mirrors tvOS `TVSourceDrawerController` and iOS `PlayerSourceMenu` capabilities:
/// - Level 1: audited/available sources support one-click direct switching, with drill-down
///   into any site for fine-grained selection.
/// - Level 2: candidate works list, per-channel episode grid & quick-matched episodes,
///   per-site keyword override + suggestions, and continue-position vs restart switch.
@MainActor
@Observable
final class MacSourceDrawerController {
    var selectedRule: OnlineSourceRule?
    var selectedWork: OnlineSourceSubject?
    var selectedChannelID: String?
    var works: [OnlineSourceSubject] = []
    var episodes: [OnlineSourceEpisode] = []
    var busy = false
    var message: String?
    var continuePosition = true
    var customKeyword: String?
    var resolvingItemID: String?
    var resolvingRuleID: String?

    @ObservationIgnored private var queryTask: Task<Void, Never>?
    @ObservationIgnored private var queryGeneration = UUID()
    @ObservationIgnored private var resolveTask: Task<Void, Never>?
    @ObservationIgnored private var resolveGeneration = UUID()
    /// Session-local cache of full episode lists fetched directly via `onlineSource.episodes`.
    @ObservationIgnored private var fetchedWorkEpisodes: [String: [OnlineSourceEpisode]] = [:]

    var isInSubPage: Bool { selectedRule != nil }

    func cancelResolve() {
        resolveGeneration = UUID()
        resolveTask?.cancel()
        resolveTask = nil
        resolvingItemID = nil
        resolvingRuleID = nil
    }

    func cancel() {
        queryGeneration = UUID()
        queryTask?.cancel()
        queryTask = nil
        cancelResolve()
        busy = false
    }

    func reset() {
        cancel()
        selectedRule = nil
        selectedWork = nil
        selectedChannelID = nil
        works = []
        episodes = []
        message = nil
        customKeyword = nil
        fetchedWorkEpisodes = [:]
    }

    func goBack() {
        queryGeneration = UUID()
        queryTask?.cancel()
        queryTask = nil
        busy = false
        message = nil
        if selectedWork != nil, works.count > 1 {
            selectedWork = nil
            selectedChannelID = nil
            episodes = []
        } else {
            selectedRule = nil
            selectedWork = nil
            selectedChannelID = nil
            works = []
            episodes = []
            customKeyword = nil
        }
    }

    func showWorksList() {
        queryGeneration = UUID()
        queryTask?.cancel()
        queryTask = nil
        busy = false
        message = nil
        selectedWork = nil
        selectedChannelID = nil
        episodes = []
    }

    func openRule(
        _ rule: OnlineSourceRule,
        model: AppModel,
        subject: Subject,
        episode: Episode,
        currentSourceID: String
    ) {
        model.pauseSourceAudit()
        if selectedRule?.id != rule.id {
            customKeyword = nil
            works = []
            episodes = []
            selectedWork = nil
            selectedChannelID = nil
        }
        selectedRule = rule
        message = nil

        let check = model.sourceCheck(for: rule, episode: episode)
        let binding = model.sourceBindings[episode.id]
        let origin = model.activePlaybackRouteID.flatMap { model.directPlaybackOrigins[$0] }
        let retained = retainedMatches(for: rule, model: model, episode: episode)

        let targetWork: OnlineSourceSubject?
        if origin?.rule.id == rule.id, let originWork = origin?.candidate?.subject {
            targetWork = originWork
        } else if binding?.ruleID == rule.id, let bound = binding?.subject {
            targetWork = bound
        } else if model.effectiveSourceStatus(for: rule, episode: episode).group == 0,
                  let checked = check.candidate?.subject {
            targetWork = checked
        } else {
            targetWork = nil
        }

        if let targetWork {
            var known = retained.map(\.subject)
            if !known.contains(targetWork) { known.insert(targetWork, at: 0) }
            works = known
            openWork(
                targetWork,
                in: rule,
                model: model,
                subject: subject,
                episode: episode,
                currentSourceID: currentSourceID
            )
        } else {
            queryWorks(for: rule, model: model, subject: subject, episode: episode, forceSearch: false)
        }
    }

    func bestCachedEpisodes(
        for work: OnlineSourceSubject,
        in rule: OnlineSourceRule,
        model: AppModel,
        episode: Episode
    ) -> [OnlineSourceEpisode] {
        let check = model.sourceCheck(for: rule, episode: episode)
        let retained = retainedMatches(for: rule, model: model, episode: episode)
        let checkEpisodes = check.candidate?.subject == work ? check.episodes : []
        let retainedEpisodes = retained.first(where: { $0.subject == work })?.episodes ?? []

        if checkEpisodes.count != retainedEpisodes.count {
            return checkEpisodes.count > retainedEpisodes.count ? checkEpisodes : retainedEpisodes
        }
        let checkChannels = ManualEpisodeLayout.channels(checkEpisodes).count
        let retainedChannels = ManualEpisodeLayout.channels(retainedEpisodes).count
        return retainedChannels > checkChannels ? retainedEpisodes : checkEpisodes
    }

    func shouldFetchFullEpisodes(
        cached: [OnlineSourceEpisode],
        for work: OnlineSourceSubject,
        in rule: OnlineSourceRule,
        forceRefresh: Bool
    ) -> Bool {
        if forceRefresh { return true }
        let key = workCacheKey(rule: rule, work: work)
        if let fetched = fetchedWorkEpisodes[key], !fetched.isEmpty {
            return false
        }
        if cached.count <= 1 { return true }
        // Single-channel cache may come from a partial/fast-path record and miss sibling lines
        // (e.g. 简中 / 繁中 on the same work page). Refresh once per session to fetch all channels.
        if ManualEpisodeLayout.channels(cached).count <= 1 { return true }
        return false
    }

    func openWork(
        _ work: OnlineSourceSubject,
        in rule: OnlineSourceRule,
        model: AppModel,
        subject: Subject,
        episode: Episode,
        currentSourceID: String = "",
        forceRefresh: Bool = false
    ) {
        selectedRule = rule
        selectedWork = work
        selectedChannelID = nil
        message = nil

        let key = workCacheKey(rule: rule, work: work)
        if !forceRefresh, let fetched = fetchedWorkEpisodes[key], !fetched.isEmpty {
            queryTask?.cancel()
            queryTask = nil
            busy = false
            episodes = fetched
            syncDefaultChannel(
                rule: rule,
                work: work,
                model: model,
                subject: subject,
                episode: episode,
                currentSourceID: currentSourceID
            )
            return
        }

        let cached = bestCachedEpisodes(for: work, in: rule, model: model, episode: episode)
        if !cached.isEmpty {
            episodes = cached
            syncDefaultChannel(
                rule: rule,
                work: work,
                model: model,
                subject: subject,
                episode: episode,
                currentSourceID: currentSourceID
            )
        }

        guard shouldFetchFullEpisodes(cached: cached, for: work, in: rule, forceRefresh: forceRefresh) else {
            queryTask?.cancel()
            queryTask = nil
            busy = false
            return
        }

        queryEpisodes(
            for: work,
            in: rule,
            model: model,
            subject: subject,
            episode: episode,
            currentSourceID: currentSourceID,
            keepExistingWhileLoading: !cached.isEmpty
        )
    }

    func refreshSelectedWorkEpisodes(
        model: AppModel,
        subject: Subject,
        episode: Episode,
        currentSourceID: String
    ) {
        guard let rule = selectedRule, let work = selectedWork else { return }
        openWork(
            work,
            in: rule,
            model: model,
            subject: subject,
            episode: episode,
            currentSourceID: currentSourceID,
            forceRefresh: true
        )
    }

    func queryWorks(
        for rule: OnlineSourceRule,
        model: AppModel,
        subject: Subject,
        episode: Episode,
        forceSearch: Bool,
        keywordOverride: String? = nil
    ) {
        queryGeneration = UUID()
        let token = queryGeneration
        queryTask?.cancel()
        selectedRule = rule
        selectedWork = nil
        selectedChannelID = nil
        episodes = []
        if let keywordOverride {
            let trimmed = keywordOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            customKeyword = trimmed.isEmpty ? nil : trimmed
        }
        message = nil

        if !forceSearch, customKeyword == nil {
            let retained = retainedMatches(for: rule, model: model, episode: episode)
            if !retained.isEmpty {
                works = retained.map(\.subject)
                busy = false
                return
            }
        }

        busy = true
        let activeKeyword = customKeyword
        queryTask = Task { @MainActor in
            do {
                try Task.checkCancellation()
                let retained = retainedMatches(for: rule, model: model, episode: episode)
                if subject.isRealCatalog, (model.catalogSubjects[subject.id]?.aliases ?? subject.aliases ?? []).isEmpty {
                    await model.refreshSubjectMetadata(subject.id)
                }
                try Task.checkCancellation()
                guard queryGeneration == token else { return }
                await model.ensureSourceSeriesHints(for: subject)
                try Task.checkCancellation()
                guard queryGeneration == token else { return }
                let context = model.sourceMatchContext(for: subject, episode: episode)
                let preferred = model.sourceKeywordHint(ruleID: rule.id, subjectID: subject.id)
                var terms = SourceSearchPlan(context: context).keywords(for: rule, preferred: preferred)
                if let activeKeyword, !activeKeyword.isEmpty {
                    let forms = SourceSearchPlan.derivedForms(for: activeKeyword, config: rule.arguments.searchConfig)
                    terms = forms + terms.filter { !forms.contains($0) }
                }
                let matcher = SourceTitleMatcher(context: context)
                var found: [OnlineSourceSubject] = []
                var seen = Set<String>()
                var termForURL: [String: String] = [:]
                for existing in retained.map(\.subject) where seen.insert(existing.url.absoluteString).inserted {
                    found.append(existing)
                }
                var errors: [String] = []
                var successes = 0
                let deadline = Date().addingTimeInterval(35)
                for (index, term) in terms.prefix(10).enumerated() {
                    if Date() >= deadline { break }
                    try Task.checkCancellation()
                    do {
                        let results = try await model.onlineSource.search(term, rule: rule, forceRefresh: forceSearch)
                        successes += 1
                        for item in results where seen.insert(item.url.absoluteString).inserted {
                            found.append(item)
                            termForURL[item.url.absoluteString] = term
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        errors.append(error.localizedDescription)
                    }
                    if found.contains(where: { matcher.identify($0.name, aliases: $0.aliases ?? []).confidence == .definite }),
                       (!forceSearch || index >= 2) {
                        break
                    }
                }
                try Task.checkCancellation()
                guard queryGeneration == token else { return }
                model.recordSourceStage(rule.id, stage: .search, success: successes > 0)
                works = found.sorted {
                    let l = confidenceRank(matcher.identify($0.name, aliases: $0.aliases ?? []).confidence)
                    let r = confidenceRank(matcher.identify($1.name, aliases: $1.aliases ?? []).confidence)
                    if l != r { return l < r }
                    return $0.name.count < $1.name.count
                }
                if let definite = works.first(where: { matcher.identify($0.name, aliases: $0.aliases ?? []).confidence == .definite }),
                   let hit = termForURL[definite.url.absoluteString] {
                    model.rememberSourceKeyword(hit, ruleID: rule.id, subjectID: subject.id)
                }
                if works.isEmpty {
                    message = errors.first.map { EpisodeSourceStatus.searchFailed.userMessage(detail: $0) }
                        ?? "未搜到匹配作品，可更换搜索词再试。"
                }
            } catch is CancellationError {
                return
            } catch {
                guard queryGeneration == token else { return }
                model.recordSourceStage(rule.id, stage: .search, success: false)
                message = (error as? any LocalizedError)?.errorDescription ?? "搜索片源失败。"
            }
            busy = false
        }
    }

    private func queryEpisodes(
        for work: OnlineSourceSubject,
        in rule: OnlineSourceRule,
        model: AppModel,
        subject: Subject,
        episode: Episode,
        currentSourceID: String,
        keepExistingWhileLoading: Bool = false
    ) {
        queryGeneration = UUID()
        let token = queryGeneration
        queryTask?.cancel()
        busy = true
        message = nil
        if !keepExistingWhileLoading {
            episodes = []
            selectedChannelID = nil
        }
        let workKey = workCacheKey(rule: rule, work: work)
        queryTask = Task { @MainActor in
            do {
                let found = try await model.onlineSource.episodes(work, rule: rule)
                try Task.checkCancellation()
                guard queryGeneration == token else { return }
                model.recordSourceStage(rule.id, stage: .episodes, success: !found.isEmpty)
                if found.isEmpty {
                    if episodes.isEmpty {
                        message = "未提取到分集线路。"
                    }
                } else {
                    fetchedWorkEpisodes[workKey] = found
                    episodes = found
                    syncDefaultChannel(
                        rule: rule,
                        work: work,
                        model: model,
                        subject: subject,
                        episode: episode,
                        currentSourceID: currentSourceID
                    )
                    // Backfill richer episode list into the current episode's audit record
                    // so direct-switch and subsequent openings see all channels immediately.
                    if model.sourceAuditKey?.contains("|\(episode.id)|") == true,
                       var existing = model.episodeSourceChecks[rule.id],
                       existing.candidate?.subject == work,
                       existing.episodes.count < found.count {
                        existing.episodes = found
                        model.episodeSourceChecks[rule.id] = existing
                        model.sourceQualityRevision &+= 1
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard queryGeneration == token else { return }
                model.recordSourceStage(rule.id, stage: .episodes, success: false)
                let detail = (error as? any LocalizedError)?.errorDescription ?? "拉取线路列表失败。"
                message = episodes.isEmpty ? detail : "刷新完整线路失败（\(detail)），当前仅显示缓存条目。"
            }
            busy = false
        }
    }

    private func workCacheKey(rule: OnlineSourceRule, work: OnlineSourceSubject) -> String {
        "\(rule.id)|\(work.url.absoluteString)"
    }

    func resolve(
        rule: OnlineSourceRule,
        work: OnlineSourceSubject,
        item: OnlineSourceEpisode,
        confirmedEpisodes: [OnlineSourceEpisode],
        model: AppModel,
        subject: Subject,
        episode: Episode,
        currentSourceID: String,
        onResolveStarted: @escaping (OnlineSourceRule, OnlineSourceEpisode) -> Void,
        onResolveFailed: @escaping (OnlineSourceRule, String) -> Void,
        onResolved: @escaping (PlaybackRoute) -> Void
    ) {
        resolveGeneration = UUID()
        let token = resolveGeneration
        resolveTask?.cancel()
        model.pauseSourceAudit()
        resolvingRuleID = rule.id
        resolvingItemID = item.id
        message = nil
        onResolveStarted(rule, item)

        let isSwitch = !currentSourceID.isEmpty
        let context = model.sourceMatchContext(for: subject, episode: episode)
        let verdict = SourceTitleMatcher(context: context).identify(work.name, aliases: work.aliases ?? [])
        let matchesEpisode = SourceEpisodeMapper().map(confirmedEpisodes, context: context, verdict: verdict)
            .exact.contains { $0.episode == item }
        let switchStart: SourceSwitchStart = !continuePosition ? .restart : (matchesEpisode ? .resume : .confirmRestart)
        let resume = isSwitch ? 0 : (model.sourceSelection?.startAt ?? model.savedResumeSeconds(for: episode))

        resolveTask = Task { @MainActor in
            do {
                try Task.checkCancellation()
                let selection = DirectSourceSelection(subject: subject, episode: episode, startAt: resume, autoStart: false)
                var route = try await model.resolveInlineSource(
                    selection: selection,
                    rule: rule,
                    startAt: resume,
                    subject: work,
                    sourceEpisode: item,
                    confirmedEpisodes: confirmedEpisodes,
                    deferSelection: isSwitch
                )
                try Task.checkCancellation()
                guard resolveGeneration == token else { return }
                if isSwitch { route.sourceSwitchStart = switchStart }
                resolvingRuleID = nil
                resolvingItemID = nil
                onResolved(route)
            } catch is CancellationError {
                guard resolveGeneration == token else { return }
                resolvingRuleID = nil
                resolvingItemID = nil
            } catch {
                guard resolveGeneration == token else { return }
                resolvingRuleID = nil
                resolvingItemID = nil
                let detail = (error as? any LocalizedError)?.errorDescription ?? ""
                let errMsg = EpisodeSourceStatus.mediaFailed.userMessage(detail: detail)
                message = errMsg
                onResolveFailed(rule, errMsg)
            }
        }
    }

    func retainedMatches(for rule: OnlineSourceRule, model: AppModel, episode: Episode) -> [OnlinePlaybackMatch] {
        let automatic = model.playbackMatchEpisodeID == episode.id
            ? model.playbackMatches.filter { $0.rule.id == rule.id } : []
        let checkMatches = model.sourceCheck(for: rule, episode: episode).matches
        if !checkMatches.isEmpty, automatic.isEmpty { return checkMatches }
        if checkMatches.isEmpty { return automatic }
        var combined = automatic
        for match in checkMatches {
            if let idx = combined.firstIndex(where: { $0.subject == match.subject }) {
                if combined[idx].episodes.isEmpty, !match.episodes.isEmpty { combined[idx] = match }
            } else {
                combined.append(match)
            }
        }
        return combined
    }

    func quickEpisodes(
        rule: OnlineSourceRule,
        work: OnlineSourceSubject,
        allEpisodes: [OnlineSourceEpisode],
        model: AppModel,
        subject: Subject,
        episode: Episode
    ) -> [OnlineSourceEpisode] {
        guard !allEpisodes.isEmpty else { return [] }
        let check = model.sourceCheck(for: rule, episode: episode)
        let binding = model.sourceBindings[episode.id]
        let context = model.sourceMatchContext(for: subject, episode: episode)
        let verdict = SourceTitleVerdict(
            confidence: .definite, reasons: [], matchedName: work.name,
            pageSeasons: [], ownSeasons: [], pagePart: nil, ownPart: nil
        )
        let mapping = SourceEpisodeMapper().map(allEpisodes, context: context, verdict: verdict)
        var candidates = (!mapping.exact.isEmpty ? mapping.exact : mapping.probable).map(\.episode)
        if let checked = check.candidate, checked.subject == work,
           allEpisodes.contains(checked.episode), !candidates.contains(checked.episode) {
            candidates.insert(checked.episode, at: 0)
        }
        if binding?.ruleID == rule.id, binding?.subject == work, let bound = binding?.episode,
           allEpisodes.contains(bound), !candidates.contains(bound) {
            candidates.insert(bound, at: 0)
        }
        return candidates
    }

    func activeChannel(in channels: [ManualEpisodeLayout]) -> ManualEpisodeLayout? {
        guard !channels.isEmpty else { return nil }
        if let selectedChannelID, let matched = channels.first(where: { $0.id == selectedChannelID }) {
            return matched
        }
        return channels.first
    }

    func syncDefaultChannel(
        rule: OnlineSourceRule,
        work: OnlineSourceSubject,
        model: AppModel,
        subject: Subject,
        episode: Episode,
        currentSourceID: String
    ) {
        let channels = ManualEpisodeLayout.channels(episodes)
        guard !channels.isEmpty else {
            selectedChannelID = nil
            return
        }
        if let selectedChannelID, channels.contains(where: { $0.id == selectedChannelID }) {
            return
        }
        if !currentSourceID.isEmpty,
           let playingChannel = channels.first(where: { $0.episodes.contains { $0.id == currentSourceID } }) {
            selectedChannelID = playingChannel.id
            return
        }
        let quick = quickEpisodes(
            rule: rule,
            work: work,
            allEpisodes: episodes,
            model: model,
            subject: subject,
            episode: episode
        )
        if let firstQuick = quick.first,
           let quickChannel = channels.first(where: { $0.episodes.contains(firstQuick) }) {
            selectedChannelID = quickChannel.id
            return
        }
        selectedChannelID = channels.first?.id
    }

    private func confidenceRank(_ c: SourceMatchConfidence) -> Int {
        switch c {
        case .definite: 0
        case .probable: 1
        case .conflict: 2
        }
    }
}
#endif
