import Foundation

public struct OnlinePlaybackCandidate: Sendable, Identifiable {
    public let rule: OnlineSourceRule
    public let subject: OnlineSourceSubject
    public let episode: OnlineSourceEpisode
    public init(rule: OnlineSourceRule, subject: OnlineSourceSubject, episode: OnlineSourceEpisode) {
        self.rule = rule; self.subject = subject; self.episode = episode
    }
    public var key: String { rule.id + "|" + subject.id + "|" + episode.id }
    public var id: String { key }
}

public struct OnlinePlaybackResult: Sendable {
    public let candidate: OnlinePlaybackCandidate
    public let asset: DirectResolvedAsset
    public init(candidate: OnlinePlaybackCandidate, asset: DirectResolvedAsset) {
        self.candidate = candidate; self.asset = asset
    }
}

/// One bounded attempt. Failed resources are excluded across player recovery;
/// source pages are reusable across episodes, expiring media URLs are never cached.
public actor OnlinePlaybackCoordinator {
    private let client: OnlineSourceClient
    private struct Cached: Sendable { let date: Date; let episodes: [OnlineSourceEpisode] }
    private var pages: [String: Cached] = [:]
    public init(client: OnlineSourceClient) { self.client = client }

    public static func normalizedTitle(_ title: String) -> String {
        let simplified = title.applyingTransform(.init("Traditional-Simplified"), reverse: false) ?? title
        return simplified.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    private static func isRegularEpisode(_ episode: OnlineSourceEpisode) -> Bool {
        SourceEpisodeMapper.isRegular(episode)
    }

    public typealias AttemptObserver = @Sendable (String, SourceAttemptStage, Bool, SourceMediaProbe?) async -> Void
    private enum SearchEvent: Sendable {
        case source(OnlinePlaybackResult?, SourceSearchOutcome)
        case settled
        case expand
        case deadline
    }

    /// Cached subject searches per `(rule.cacheIdentity, title)` so resolving the
    /// next episode or switching sources reuses discovered subject entries cleanly (#4).
    private var subjectSearchCache: [String: CachedSubjectSearch] = [:]
    private struct CachedSubjectSearch: Sendable { let date: Date; let results: [OnlineSourceSubject] }

    public func refresh(_ rules: [OnlineSourceRule]) async {
        let prefixes = rules.map { $0.cacheIdentity + "|" }
        pages = pages.filter { key, _ in !prefixes.contains(where: { key.hasPrefix($0) }) }
        subjectSearchCache = subjectSearchCache.filter { key, _ in !prefixes.contains(where: { key.hasPrefix($0) }) }
        await client.invalidateSearch(for: rules)
    }

    public func find(titles: [String], number: Double, rules: [OnlineSourceRule],
                     remembered: OnlinePlaybackCandidate? = nil, rememberedNumber: Double? = nil,
                     rememberedBgmSort: Double? = nil,
                     preferredRuleIDs: [String] = [], excluding: Set<String> = [], health: [String: SourceHealth] = [:],
                     context: SourceMatchContext? = nil, keywordHints: [String: String] = [:],
                     selectionPreferences: SourceSelectionPreferences = .init(),
                     status: @escaping @Sendable (String) async -> Void = { _ in },
                     onCandidates: (@Sendable ([OnlinePlaybackCandidate]) async -> Void)? = nil,
                     onMatches: (@Sendable ([OnlinePlaybackMatch]) async -> Void)? = nil,
                     onSourceState: (@Sendable (String, String) async -> Void)? = nil,
                     onSourceOutcome: (@Sendable (SourceSearchOutcome) async -> Void)? = nil,
                     onAttempt: AttemptObserver? = nil) async throws -> OnlinePlaybackResult {
        guard number.isFinite, number >= 0 else { throw DirectServiceError("章节编号无效，请手动核对。") }
        let matchContext = context ?? SourceMatchContext(searchNames: titles, sort: number)
        if let remembered, !excluding.contains(remembered.key) {
            await status("正在连接上次使用的线路")
            do {
                return try await onlinePlaybackDeadline(seconds: 6) { [self] in
                    let list = try await episodes(remembered.subject, rule: remembered.rule)
                    let episode: OnlineSourceEpisode?
                    if let rememberedBgmSort,
                       let position = Self.rememberedPosition(list, remembered: remembered) {
                        let channel = ManualEpisodeLayout.channels(list)[position.channelIndex]
                        let inferredOffset = remembered.episode.number.map { $0 - rememberedBgmSort }
                        if let index = Self.resolveRememberedTargetIndex(
                            in: channel.episodes,
                            baseIndex: position.episodeIndex,
                            playedAsSort: rememberedBgmSort,
                            targetSort: number,
                            episodeOffset: inferredOffset
                        ) {
                            episode = channel.episodes[index]
                        } else {
                            episode = nil
                        }
                    } else if rememberedBgmSort.map({ abs($0 - number) < 0.0001 }) ?? true {
                        // A missing anchor is never restored by a number on another line.
                        episode = list.first { $0 == remembered.episode }
                    } else {
                        episode = nil
                    }
                    guard let episode else { throw DirectServiceError("已保存的章节发生变化。") }
                    let candidate = OnlinePlaybackCandidate(rule: remembered.rule, subject: remembered.subject, episode: episode)
                    guard !excluding.contains(candidate.key) else { throw DirectServiceError("此线路本次已失败。") }
                    return try await resolveCandidate(candidate, onAttempt: onAttempt)
                }
            } catch is CancellationError { throw CancellationError() } catch { }
        }
        // Cooling only demotes a source: when every source is cooling down (for
        // example after a network outage) automatic playback must still try
        // them instead of waiting for a deadline with no tasks or failing for
        // ten minutes. The user can always pick a line manually as well.
        let allSupported = rules.filter(\.supported)
        let notCooling = allSupported.filter { !(health[$0.id]?.isCircuitOpen ?? false) }
        let effectiveOrder = selectionPreferences.orderedRuleIDs.isEmpty ? preferredRuleIDs : selectionPreferences.orderedRuleIDs
        let supported = (notCooling.isEmpty ? allSupported : notCooling).sorted { lhs, rhs in
            let li = health[lhs.id]?.isCircuitOpen ?? false
            let ri = health[rhs.id]?.isCircuitOpen ?? false
            if li != ri { return !li }
            let lp = effectiveOrder.firstIndex(of: lhs.id) ?? Int.max
            let rp = effectiveOrder.firstIndex(of: rhs.id) ?? Int.max
            if !selectionPreferences.orderedRuleIDs.isEmpty, lp != rp { return lp < rp }
            let lq = (health[lhs.id]?.qualityScore() ?? SourceHealth().qualityScore()) + Self.tierPriorityBias(lhs.arguments.tier) + (lhs.isProxyPreferred ? -6 : 0)
            let rq = (health[rhs.id]?.qualityScore() ?? SourceHealth().qualityScore()) + Self.tierPriorityBias(rhs.arguments.tier) + (rhs.isProxyPreferred ? -6 : 0)
            if lq != rq { return lq > rq }
            if lp != rp { return lp < rp }
            if lhs.arguments.tier != rhs.arguments.tier { return (lhs.arguments.tier ?? 2) < (rhs.arguments.tier ?? 2) }
            return lhs.name < rhs.name
        }
        guard !supported.isEmpty else {
            throw OnlinePlaybackFailure(outcomes: [])
        }
        await status("正在查找本集可用线路")
        return try await withThrowingTaskGroup(of: SearchEvent.self) { group in
            var cursor = 0, running = 0
            var ready: [OnlinePlaybackResult] = []
            var outcomes: [String: SourceSearchOutcome] = [:]
            var settledScheduled = false
            var fastSettledScheduled = false
            group.addTask { try await Task.sleep(for: .seconds(20)); return .deadline }
            group.addTask { try await Task.sleep(for: .seconds(4)); return .expand }
            defer { group.cancelAll() }
            func enqueue() {
                guard cursor < supported.count else { return }
                let rule = supported[cursor]; cursor += 1; running += 1
                group.addTask { [self] in
                    await onSourceState?(rule.name, "查询中")
                    do {
                        let batch = try await onlinePlaybackDeadline(seconds: 12) { [self] in
                            let batch = try await matchCandidates(context: matchContext, number: number, rule: rule,
                                                                  excluding: excluding, onAttempt: onAttempt, onPartial: onMatches,
                                                                  preferredKeyword: keywordHints[rule.id])
                            await onCandidates?(batch.playable)
                            return batch
                        }
                        var outcome = batch.outcome
                        var result: OnlinePlaybackResult?
                        if !batch.playable.isEmpty {
                            await onSourceState?(rule.name, "正在探测媒体")
                            result = try await resolveBest(Array(batch.playable.prefix(6)), health: health[rule.id], preferences: selectionPreferences, onAttempt: onAttempt)
                            if result == nil {
                                outcome = SourceSearchOutcome(
                                    ruleID: rule.id, ruleName: rule.name, status: .mediaFailed,
                                    detail: "\(batch.playable.count) 条确定线路的地址解析或媒体抽样均失败",
                                    searchResultCount: batch.outcome.searchResultCount,
                                    matchCount: batch.outcome.matchCount,
                                    keywordCount: batch.outcome.keywordCount
                                )
                            } else {
                                outcome = SourceSearchOutcome(
                                    ruleID: rule.id, ruleName: rule.name, status: .sampled,
                                    detail: "媒体抽样通过", searchResultCount: batch.outcome.searchResultCount,
                                    matchCount: batch.outcome.matchCount, keywordCount: batch.outcome.keywordCount
                                )
                            }
                        }
                        await onSourceOutcome?(outcome)
                        await onSourceState?(rule.name, result == nil ? outcome.summary : "媒体抽样通过")
                        return .source(result, outcome)
                    } catch is CancellationError { throw CancellationError() }
                    catch {
                        try Task.checkCancellation()
                        let timedOut = (error as? DirectServiceError)?.kind == .timeout
                            || ((error as? any LocalizedError)?.errorDescription?.contains("超时") ?? false)
                        let outcome = SourceSearchOutcome(
                            ruleID: rule.id,
                            ruleName: rule.name,
                            status: timedOut ? .timedOut : .searchFailed,
                            detail: Self.short(error.localizedDescription)
                        )
                        await onSourceOutcome?(outcome)
                        await onSourceState?(rule.name, timedOut ? "查询超时" : "查询或页面解析失败")
                        return .source(nil, outcome)
                    }
                }
            }
            for _ in 0..<min(8, supported.count) { enqueue() }
            while let event = try await group.next() {
                try Task.checkCancellation()
                switch event {
                case let .source(result, outcome):
                    running -= 1
                    outcomes[outcome.ruleID] = outcome
                    if let result {
                        ready.append(result)
                        let cleanPreferred = Self.isCleanPreferredResult(result, preferences: selectionPreferences)
                        if !settledScheduled {
                            settledScheduled = true
                            await status("正在比较可用线路")
                            let fastClean = cleanPreferred
                                && (result.asset.probe?.elapsedSeconds ?? 99) < 1.5
                                && (result.asset.probe?.sampleBytesPerSecond ?? 0) >= 512_000
                            let delayMs = fastClean ? 600 : (cleanPreferred ? 1200 : 2800)
                            group.addTask { try await Task.sleep(for: .milliseconds(delayMs)); return .settled }
                        } else if cleanPreferred && !fastSettledScheduled {
                            fastSettledScheduled = true
                            group.addTask { try await Task.sleep(for: .milliseconds(400)); return .settled }
                        }
                    }
                    if ready.isEmpty { enqueue() }
                    if running > 0 { continue }
                case .expand:
                    if ready.isEmpty { for _ in 0..<max(0, 12 - running) { enqueue() } }
                    continue
                case .settled, .deadline: break
                }
                if let best = ready.max(by: { Self.rank($0, health: health[$0.candidate.rule.id], preferences: selectionPreferences) < Self.rank($1, health: health[$1.candidate.rule.id], preferences: selectionPreferences) }) {
                    return best
                }
                if running == 0 || { if case .deadline = event { return true }; return false }() { break }
            }
            throw OnlinePlaybackFailure(outcomes: Array(outcomes.values))
        }
    }

    private static func safeAdvance(_ list: [OnlineSourceEpisode], base: Int, target: Int) -> Bool {
        guard list.indices.contains(base), list.indices.contains(target) else { return false }
        if base == target { return true }
        guard let number = list[base].number else { return false }
        return (min(base,target)...max(base,target)).allSatisfy {
            SourceEpisodeMapper.isRegular(list[$0]) && list[$0].number == number + Double($0 - base)
        }
    }

    /// Resolves the target episode inside a remembered channel, first trying
    /// direct contiguous index advance and then falling back to a unique regular
    /// numbered episode at `anchorNumber + delta` when only numbered fractional/recap
    /// specials (e.g. `14.5 总集篇`, `SP1`) sit between the anchor and the target.
    /// Unnumbered bonus clips (e.g. `Making01`) are never silently skipped.
    private static func resolveRememberedTargetIndex(
        in episodes: [OnlineSourceEpisode],
        baseIndex: Int,
        playedAsSort: Double,
        targetSort: Double,
        episodeOffset: Double?
    ) -> Int? {
        guard episodes.indices.contains(baseIndex) else { return nil }
        if abs(targetSort - playedAsSort) < 0.0001 { return baseIndex }
        if let directIndex = ManualEpisodeLayout.offsetIndex(
            from: playedAsSort, to: targetSort, baseIndex: baseIndex
        ), episodes.indices.contains(directIndex),
           safeAdvance(episodes, base: baseIndex, target: directIndex) {
            return directIndex
        }

        // Only regular integer deltas can bridge interleaved fractional specials/recaps.
        guard playedAsSort.isFinite, targetSort.isFinite,
              abs(playedAsSort.rounded() - playedAsSort) < 0.0001,
              abs(targetSort.rounded() - targetSort) < 0.0001 else {
            return nil
        }
        let anchorNumber = episodes[baseIndex].number ?? episodeOffset.map { playedAsSort + $0 }
        guard let anchorNumber, anchorNumber.isFinite,
              abs(anchorNumber.rounded() - anchorNumber) < 0.0001 else {
            return nil
        }
        let expectedNumber = anchorNumber + (targetSort - playedAsSort)
        guard expectedNumber >= 0 else { return nil }

        let matches = episodes.indices.filter { idx in
            let ep = episodes[idx]
            return SourceEpisodeMapper.isRegular(ep)
                && ep.number.map { abs($0 - expectedNumber) < 0.001 } == true
        }
        guard matches.count == 1, let targetIndex = matches.first else { return nil }

        // Every intermediate entry must be either a regular episode or a clearly
        // identified special/fractional recap (never an unnumbered bonus like Making01).
        let low = min(baseIndex, targetIndex)
        let high = max(baseIndex, targetIndex)
        let allSafeBetween = (low...high).allSatisfy { idx in
            let ep = episodes[idx]
            if ep.contentKind == "bonus" { return false }
            if SourceEpisodeMapper.isRegular(ep) { return true }
            if let num = ep.number, abs(num.rounded() - num) > 0.0001 { return true }
            return ep.contentKind == "special"
                || ep.title.range(of: #"(?i)SP\d*|总集篇|總集篇|特别篇|特別篇|OVA|OAD|番外"#, options: .regularExpression) != nil
        }
        return allSafeBetween ? targetIndex : nil
    }

    private struct RememberedPosition {
        let channelIndex: Int
        let episodeIndex: Int
    }

    private static func rememberedPosition(_ list: [OnlineSourceEpisode], remembered: OnlinePlaybackCandidate) -> RememberedPosition? {
        let channels = ManualEpisodeLayout.channels(list)
        if let channelIndex = channels.firstIndex(where: { $0.name == remembered.episode.channel }),
           let episodeIndex = channels[channelIndex].episodes.firstIndex(where: { $0 == remembered.episode }) {
            return RememberedPosition(channelIndex: channelIndex, episodeIndex: episodeIndex)
        }
        if let channelIndex = channels.firstIndex(where: { $0.episodes.contains { $0 == remembered.episode } }),
           let episodeIndex = channels[channelIndex].episodes.firstIndex(where: { $0 == remembered.episode }) {
            return RememberedPosition(channelIndex: channelIndex, episodeIndex: episodeIndex)
        }
        return nil
    }

    private static func tierPriorityBias(_ tier: Int?) -> Double {
        guard let tier else { return 0 }
        if tier <= 0 { return 14 }
        if tier == 1 { return 2 }
        return -12
    }

    private static func isCleanPreferredResult(
        _ result: OnlinePlaybackResult,
        preferences: SourceSelectionPreferences
    ) -> Bool {
        let host = result.asset.probe?.mediaHost ?? result.asset.url.host
        if MediaHostReputation.isAdHeavyOrDemoted(host, demoted: preferences.demotedMediaHosts) {
            return false
        }
        return result.candidate.rule.arguments.tier == 0
            || preferences.orderedRuleIDs.first == result.candidate.rule.id
    }

    static func speedBonus(for probe: SourceMediaProbe?) -> Double {
        guard let bps = probe?.sampleBytesPerSecond, bps.isFinite, bps > 0 else { return 0 }
        if bps >= 512_000 {
            return 4 + min(4, log2(bps / 512_000) * 1.33)
        }
        if bps < 128_000 {
            return max(-14, -6 - (128_000 - bps) / 16_000)
        }
        return ((bps - 128_000) / (512_000 - 128_000)) * 4
    }

    static func rank(
        _ result: OnlinePlaybackResult,
        health: SourceHealth?,
        preferences: SourceSelectionPreferences = .init()
    ) -> Double {
        let probe = result.asset.probe
        let effectiveHeight = probe?.height ?? health?.lastHeight
        let mediaHost = probe?.mediaHost ?? result.asset.url.host
        let bonus = preferences.scoreBonus(
            ruleID: result.candidate.rule.id,
            channelName: result.candidate.episode.channel,
            episodeTitle: result.candidate.episode.title,
            height: effectiveHeight,
            tier: result.candidate.rule.arguments.tier,
            channelTiers: result.candidate.rule.arguments.channelTiers,
            mediaHost: mediaHost,
            contentLength: probe?.contentLength,
            declaredBitrate: probe?.declaredBitrate
        )
        return (health ?? SourceHealth()).qualityScore()
            + bonus
            + speedBonus(for: probe)
            + (result.candidate.rule.isProxyPreferred ? -6 : 0)
            - min(8, probe?.elapsedSeconds ?? 0)
    }

    private static func candidateResolveBudget(for rule: OnlineSourceRule) -> Double {
        rule.mayUseWebKit ? 16 : 6
    }

    private func resolveCandidate(_ candidate: OnlinePlaybackCandidate, onAttempt: AttemptObserver?) async throws -> OnlinePlaybackResult {
        let sampled = try await client.resolvePlayable(candidate.episode, rule: candidate.rule, subject: candidate.subject) {
            stage, success, probe in
            await onAttempt?(candidate.rule.id, stage, success, probe)
        }
        return .init(candidate: candidate, asset: sampled)
    }

    private enum ChannelProbeEvent: Sendable {
        case resolved(OnlinePlaybackResult?)
        case settled
    }

    private func resolveBest(
        _ candidates: [OnlinePlaybackCandidate],
        health: SourceHealth?,
        preferences: SourceSelectionPreferences = .init(),
        onAttempt: AttemptObserver?
    ) async throws -> OnlinePlaybackResult? {
        let ordered = candidates.sorted { lhs, rhs in
            let lb = preferences.scoreBonus(
                ruleID: lhs.rule.id,
                channelName: lhs.episode.channel,
                episodeTitle: lhs.episode.title,
                height: nil,
                tier: lhs.rule.arguments.tier,
                channelTiers: lhs.rule.arguments.channelTiers,
                mediaHost: nil,
                contentLength: nil,
                declaredBitrate: nil
            )
            let rb = preferences.scoreBonus(
                ruleID: rhs.rule.id,
                channelName: rhs.episode.channel,
                episodeTitle: rhs.episode.title,
                height: nil,
                tier: rhs.rule.arguments.tier,
                channelTiers: rhs.rule.arguments.channelTiers,
                mediaHost: nil,
                contentLength: nil,
                declaredBitrate: nil
            )
            return lb > rb
        }
        guard ordered.count > 1 else {
            guard let only = ordered.first else { return nil }
            let timeout = Self.candidateResolveBudget(for: only.rule)
            do {
                return try await onlinePlaybackDeadline(seconds: timeout) { [self] in
                    try await resolveCandidate(only, onAttempt: onAttempt)
                }
            } catch is CancellationError { throw CancellationError() }
            catch { return nil }
        }
        let maxConcurrency = ordered.first?.rule.mayUseWebKit == true ? 1 : 3
        return try await withThrowingTaskGroup(of: ChannelProbeEvent.self) { group in
            var cursor = 0
            var running = 0
            var resolved: [OnlinePlaybackResult] = []
            var settledScheduled = false
            func enqueue() {
                guard cursor < ordered.count else { return }
                let candidate = ordered[cursor]; cursor += 1; running += 1
                let timeout = Self.candidateResolveBudget(for: candidate.rule)
                group.addTask { [self] in
                    do {
                        let result = try await onlinePlaybackDeadline(seconds: timeout) { [self] in
                            try await resolveCandidate(candidate, onAttempt: onAttempt)
                        }
                        return .resolved(result)
                    } catch is CancellationError { throw CancellationError() }
                    catch { return .resolved(nil) }
                }
            }
            for _ in 0..<min(maxConcurrency, ordered.count) { enqueue() }
            defer { group.cancelAll() }
            while let event = try await group.next() {
                try Task.checkCancellation()
                switch event {
                case let .resolved(result):
                    running -= 1
                    if let result {
                        resolved.append(result)
                        if resolved.count == 1 && running > 0 && !settledScheduled {
                            settledScheduled = true
                            group.addTask { try await Task.sleep(for: .milliseconds(500)); return .settled }
                        }
                    } else if resolved.isEmpty {
                        enqueue()
                    }
                    if running > 0 { continue }
                case .settled:
                    break
                }
                if let best = resolved.max(by: {
                    Self.rank($0, health: health, preferences: preferences) < Self.rank($1, health: health, preferences: preferences)
                }) {
                    return best
                }
                if running == 0 { break }
            }
            return nil
        }
    }

    private actor PartialMatches {
        var values: [OnlinePlaybackMatch] = []
        func save(_ matches: [OnlinePlaybackMatch]) {
            for match in matches {
                if let index = values.firstIndex(where: { $0.id == match.id }) { values[index] = match }
                else { values.append(match) }
            }
        }
    }

    public typealias MediaInspector = @Sendable (DirectResolvedAsset) async throws -> SourceMediaProbe

    /// Bounds for the background scan. The fast pass intentionally stays on the
    /// lightweight media sample; the full AVPlayer trial is an on-demand check.
    public struct ScanOptions: Sendable {
        public var concurrency: Int
        public var budgetSeconds: Double?
        public var maxKeywords: Int?
        public var maxCandidates: Int?
        public var keywordHints: [String: String]
        public var selectionPreferences: SourceSelectionPreferences
        public var inspect: MediaInspector?

        public init(concurrency: Int = 3, budgetSeconds: Double? = 20,
                    maxKeywords: Int? = 3, maxCandidates: Int? = 2,
                    keywordHints: [String: String] = [:],
                    selectionPreferences: SourceSelectionPreferences = .init(),
                    inspect: MediaInspector? = nil) {
            self.concurrency = concurrency
            self.budgetSeconds = budgetSeconds
            self.maxKeywords = maxKeywords
            self.maxCandidates = maxCandidates
            self.keywordHints = keywordHints
            self.selectionPreferences = selectionPreferences
            self.inspect = inspect
        }
    }

    /// One station for this exact episode. No global health result is inferred from an empty match.
    public func checkSource(titles: [String], number: Double, rule: OnlineSourceRule,
                            context: SourceMatchContext? = nil,
                            inspect: MediaInspector? = nil,
                            budgetSeconds: Double? = nil,
                            maxKeywords: Int? = nil,
                            maxCandidates: Int? = nil,
                            preferredKeyword: String? = nil,
                            selectionPreferences: SourceSelectionPreferences = .init(),
                            onPartialMatches: (@Sendable ([OnlinePlaybackMatch]) async -> Void)? = nil) async throws -> EpisodeSourceCheck {
        guard rule.supported else { return .init(ruleID: rule.id, status: .unsupported) }
        let matchContext = context ?? SourceMatchContext(searchNames: titles, sort: number)
        let batch: CandidateBatch
        let partial = PartialMatches()
        let matchBudget = budgetSeconds ?? (rule.stableID == nil ? 12 : 20)
        do {
            batch = try await onlinePlaybackDeadline(seconds: matchBudget) { [self] in
                try await matchCandidates(context: matchContext, number: number, rule: rule,
                                          excluding: [], onAttempt: nil, onPartial: { matches in
                                              await partial.save(matches)
                                              await onPartialMatches?(matches)
                                          },
                                          preferredKeyword: preferredKeyword,
                                          maxKeywords: maxKeywords)
            }
        } catch is CancellationError { throw CancellationError() }
        catch {
            try Task.checkCancellation()
            let retained = await partial.values
            let retainedEpisodes = retained.first(where: { !$0.episodes.isEmpty })?.episodes ?? []
            let timedOut = (error as? DirectServiceError)?.kind == .timeout
                || ((error as? any LocalizedError)?.errorDescription?.contains("超时") ?? false)
            return .init(ruleID: rule.id, status: (retained.isEmpty && !timedOut) ? .searchFailed : .timedOut,
                         reason: retained.isEmpty
                             ? error.localizedDescription
                             : "匹配超时 · 已保留候选作品，可手动打开或重试",
                         episodes: retainedEpisodes,
                         matches: retained)
        }
        await onPartialMatches?(batch.matches)
        guard !batch.playable.isEmpty else {
            return try await checkPendingBatch(
                batch,
                rule: rule,
                context: matchContext,
                inspect: inspect,
                maxCandidates: maxCandidates,
                selectionPreferences: selectionPreferences
            )
        }
        let orderedPlayable = batch.playable.sorted { lhs, rhs in
            let lb = selectionPreferences.scoreBonus(
                ruleID: lhs.rule.id,
                channelName: lhs.episode.channel,
                episodeTitle: lhs.episode.title,
                height: nil,
                tier: lhs.rule.arguments.tier,
                channelTiers: lhs.rule.arguments.channelTiers,
                mediaHost: nil,
                contentLength: nil,
                declaredBitrate: nil
            )
            let rb = selectionPreferences.scoreBonus(
                ruleID: rhs.rule.id,
                channelName: rhs.episode.channel,
                episodeTitle: rhs.episode.title,
                height: nil,
                tier: rhs.rule.arguments.tier,
                channelTiers: rhs.rule.arguments.channelTiers,
                mediaHost: nil,
                contentLength: nil,
                declaredBitrate: nil
            )
            return lb > rb
        }
        let targetCandidates = Array(orderedPlayable.prefix(maxCandidates ?? orderedPlayable.count))
        var lastError: (any Error)?
        if targetCandidates.count <= 1 {
            for candidate in targetCandidates {
                let timeout = Self.candidateResolveBudget(for: candidate.rule)
                do {
                    let result = try await onlinePlaybackDeadline(seconds: timeout) { [self] in
                        try await resolveCandidate(candidate, onAttempt: nil)
                    }
                    let metadata = try await inspect?(result.asset) ?? result.asset.probe
                    return .init(ruleID: rule.id, status: inspect == nil ? .sampled : .ready,
                                 probe: metadata, candidate: candidate, episodes: batch.matches.first(where: { $0.subject == candidate.subject })?.episodes ?? [],
                                 matches: batch.matches)
                } catch is CancellationError { throw CancellationError() }
                catch { lastError = error }
            }
        } else {
            let maxConcurrency = rule.mayUseWebKit ? 1 : 3
            let result: EpisodeSourceCheck? = try await withThrowingTaskGroup(
                of: Result<EpisodeSourceCheck, any Error>.self,
                returning: EpisodeSourceCheck?.self
            ) { group in
                var cursor = 0
                var running = 0
                func enqueue() {
                    guard cursor < targetCandidates.count else { return }
                    let candidate = targetCandidates[cursor]; cursor += 1; running += 1
                    let timeout = Self.candidateResolveBudget(for: candidate.rule)
                    group.addTask { [self] in
                        do {
                            let resolved = try await onlinePlaybackDeadline(seconds: timeout) { [self] in
                                try await resolveCandidate(candidate, onAttempt: nil)
                            }
                            let metadata = try await inspect?(resolved.asset) ?? resolved.asset.probe
                            let check = EpisodeSourceCheck(
                                ruleID: rule.id,
                                status: inspect == nil ? .sampled : .ready,
                                probe: metadata,
                                candidate: candidate,
                                episodes: batch.matches.first(where: { $0.subject == candidate.subject })?.episodes ?? [],
                                matches: batch.matches
                            )
                            return .success(check)
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            return .failure(error)
                        }
                    }
                }
                for _ in 0..<min(maxConcurrency, targetCandidates.count) { enqueue() }
                defer { group.cancelAll() }
                while let event = try await group.next() {
                    running -= 1
                    switch event {
                    case .success(let check):
                        return check
                    case .failure(let error):
                        lastError = error
                        enqueue()
                    }
                }
                return nil
            }
            if let result { return result }
        }
        return .init(ruleID: rule.id, status: .mediaFailed,
                     reason: lastError?.localizedDescription ?? "所有确定线路均未通过媒体解析或试播",
                     episodes: batch.episodesForManual, matches: batch.matches)
    }

    private func checkPendingBatch(
        _ batch: CandidateBatch,
        rule: OnlineSourceRule,
        context: SourceMatchContext,
        inspect: MediaInspector?,
        maxCandidates: Int?,
        selectionPreferences: SourceSelectionPreferences
    ) async throws -> EpisodeSourceCheck {
        let probeableStatuses: Set<EpisodeSourceStatus> = [.nameNeedsConfirmation, .episodeUnmapped, .ambiguous]
        guard probeableStatuses.contains(batch.outcome.status), maxCandidates != 0 else {
            return .init(
                ruleID: rule.id,
                status: batch.outcome.status,
                reason: batch.outcome.summary,
                episodes: batch.episodesForManual,
                matches: batch.matches
            )
        }

        var matches = batch.matches
        if batch.outcome.status == .ambiguous {
            var fetchedCount = 0
            for index in matches.indices where !matches[index].pageAttempted && matches[index].confidence == .definite {
                guard fetchedCount < 2 else { break }
                fetchedCount += 1
                let existing = matches[index]
                do {
                    let list = try await episodes(existing.subject, rule: rule)
                    let mapping = SourceEpisodeMapper().map(list, context: context, verdict: existing.titleVerdict)
                    matches[index] = OnlinePlaybackMatch(
                        rule: rule,
                        subject: existing.subject,
                        titleVerdict: existing.titleVerdict,
                        episodeMapping: mapping,
                        episodes: list,
                        searchKeyword: existing.searchKeyword,
                        isAmbiguous: existing.isAmbiguous,
                        pageError: nil,
                        pageAttempted: true
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    try Task.checkCancellation()
                    matches[index] = OnlinePlaybackMatch(
                        rule: rule,
                        subject: existing.subject,
                        titleVerdict: existing.titleVerdict,
                        episodeMapping: existing.episodeMapping,
                        episodes: [],
                        searchKeyword: existing.searchKeyword,
                        isAmbiguous: existing.isAmbiguous,
                        pageError: Self.short(error.localizedDescription),
                        pageAttempted: true
                    )
                }
            }
        }

        let episodesForManual = matches.first(where: { !$0.episodes.isEmpty })?.episodes ?? batch.episodesForManual
        var seenKeys = Set<String>()
        var pendingPairs: [(match: OnlinePlaybackMatch, candidate: OnlinePlaybackCandidate)] = []
        let sortedMatches = matches
            .filter { $0.pageError == nil && !$0.episodes.isEmpty && $0.confidence != .conflict }
            .sorted { Self.verdictRank($0.confidence) < Self.verdictRank($1.confidence) }
        for match in sortedMatches {
            let candidates = match.exactEpisodes + match.suggestedEpisodes
            for ep in candidates {
                let cand = OnlinePlaybackCandidate(rule: rule, subject: match.subject, episode: ep)
                if seenKeys.insert(cand.key).inserted {
                    pendingPairs.append((match, cand))
                }
            }
        }

        pendingPairs.sort { lhs, rhs in
            let lb = selectionPreferences.scoreBonus(
                ruleID: lhs.candidate.rule.id,
                channelName: lhs.candidate.episode.channel,
                episodeTitle: lhs.candidate.episode.title,
                height: nil,
                tier: lhs.candidate.rule.arguments.tier,
                channelTiers: lhs.candidate.rule.arguments.channelTiers,
                mediaHost: nil,
                contentLength: nil,
                declaredBitrate: nil
            )
            let rb = selectionPreferences.scoreBonus(
                ruleID: rhs.candidate.rule.id,
                channelName: rhs.candidate.episode.channel,
                episodeTitle: rhs.candidate.episode.title,
                height: nil,
                tier: rhs.candidate.rule.arguments.tier,
                channelTiers: rhs.candidate.rule.arguments.channelTiers,
                mediaHost: nil,
                contentLength: nil,
                declaredBitrate: nil
            )
            return lb > rb
        }

        let probeBudget = min(maxCandidates ?? 2, 2)
        let targets = Array(pendingPairs.prefix(max(0, probeBudget)))
        guard !targets.isEmpty else {
            return .init(
                ruleID: rule.id,
                status: batch.outcome.status,
                reason: batch.outcome.summary,
                episodes: episodesForManual,
                matches: matches
            )
        }

        var lastError: (any Error)?
        let resolveTimeout = Self.candidateResolveBudget(for: rule)
        for pair in targets {
            do {
                let resolved = try await onlinePlaybackDeadline(seconds: resolveTimeout) { [self] in
                    try await resolveCandidate(pair.candidate, onAttempt: nil)
                }
                let metadata = try await inspect?(resolved.asset) ?? resolved.asset.probe
                return .init(
                    ruleID: rule.id,
                    status: batch.outcome.status,
                    reason: batch.outcome.summary,
                    probe: metadata,
                    candidate: pair.candidate,
                    episodes: pair.match.episodes,
                    matches: matches
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }

        return .init(
            ruleID: rule.id,
            status: .mediaFailed,
            reason: lastError?.localizedDescription ?? "候选线路媒体解析或试播失败",
            episodes: episodesForManual,
            matches: matches
        )
    }

    /// A bounded fast continuation after playback starts. The default options
    /// deliberately stop at the lightweight media sample and cap the work per
    /// station; the full AVPlayer trial remains an on-demand check.
    ///
    /// Rules that may invoke the serialized headless WebKit sniffer run in a
    /// dedicated 1-wide lane so slow WebView sniffs never starve fast HTTP
    /// stations or queue-pile behind the single WebKit gate.
    public func scan(titles: [String], number: Double, rules: [OnlineSourceRule],
                     context: SourceMatchContext? = nil,
                     inspect: MediaInspector? = nil,
                     permit: @escaping @Sendable () async -> Bool = { true },
                     options: ScanOptions = .init(),
                     onUpdate: @escaping @Sendable (EpisodeSourceCheck) async -> Void) async throws {
        let effectiveInspect = options.inspect ?? inspect
        let fastConcurrency = max(1, options.concurrency)
        let fastRules = rules.filter { !$0.mayUseWebKit }
        let webKitRules = rules.filter { $0.mayUseWebKit }

        func scanLane(
            _ laneRules: [OnlineSourceRule],
            concurrency: Int,
            isWebKitLane: Bool
        ) async throws {
            guard !laneRules.isEmpty else { return }
            try await withThrowingTaskGroup(of: Void.self) { group in
                var cursor = 0
                func enqueue() {
                    guard cursor < laneRules.count else { return }
                    let rule = laneRules[cursor]; cursor += 1
                    group.addTask { [self] in
                        while !(await permit()) {
                            try Task.checkCancellation()
                            try await Task.sleep(for: .milliseconds(250))
                        }
                        try Task.checkCancellation()
                        await onUpdate(.init(ruleID: rule.id, status: .checking))
                        let retained = PartialMatches()
                        do {
                            let baseBudget = options.budgetSeconds ?? 20
                            // WebKit-capable rules need headroom for HTML probes + 10s sniff +
                            // media sample; preserve tiny caller-supplied test budgets verbatim.
                            let budget = (isWebKitLane && (options.budgetSeconds == nil || baseBudget >= 15))
                                ? max(baseBudget, 28)
                                : baseBudget
                            // Leave enough headroom after matching so media probing can
                            // verify candidates without hitting the outer scan deadline.
                            let matchBudget = isWebKitLane
                                ? max(4, min(budget - 16, 10))
                                : max(4, min(budget - 7, budget * 0.5))
                            let result = try await onlinePlaybackDeadline(seconds: budget) { [self] in
                                try await checkSource(titles: titles, number: number, rule: rule,
                                                      context: context, inspect: effectiveInspect,
                                                      budgetSeconds: matchBudget,
                                                      maxKeywords: options.maxKeywords,
                                                      maxCandidates: options.maxCandidates,
                                                      preferredKeyword: options.keywordHints[rule.id],
                                                      selectionPreferences: options.selectionPreferences,
                                                      onPartialMatches: { await retained.save($0) })
                            }
                            try Task.checkCancellation()
                            await onUpdate(result)
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            // A budget expiry means "unknown", not "this episode is
                            // unavailable". Keep any discovered works/episodes so the
                            // user can still inspect or retry manually.
                            let timedOut = (error as? DirectServiceError)?.kind == .timeout
                                || ((error as? any LocalizedError)?.errorDescription?.contains("超时") ?? false)
                            let partialMatches = await retained.values
                            let partialEpisodes = partialMatches.first(where: { !$0.episodes.isEmpty })?.episodes ?? []
                            let reason: String
                            if timedOut {
                                reason = partialMatches.isEmpty
                                    ? "后台检测超时，可手动重试"
                                    : "探测超时 · 已保留候选作品，可手动打开或重试"
                            } else {
                                reason = "后台检测失败，可手动重试"
                            }
                            await onUpdate(.init(ruleID: rule.id,
                                                 status: timedOut ? .timedOut : .failed,
                                                 reason: reason,
                                                 episodes: partialEpisodes,
                                                 matches: partialMatches))
                        }
                    }
                }
                for _ in 0..<min(concurrency, laneRules.count) { enqueue() }
                while let _ = try await group.next() { try Task.checkCancellation(); enqueue() }
            }
        }

        try await withThrowingTaskGroup(of: Void.self) { lanes in
            if !fastRules.isEmpty {
                lanes.addTask {
                    try await scanLane(fastRules, concurrency: fastConcurrency, isWebKitLane: false)
                }
            }
            if !webKitRules.isEmpty {
                lanes.addTask {
                    try await scanLane(webKitRules, concurrency: 1, isWebKitLane: true)
                }
            }
            try await lanes.waitForAll()
        }
    }

    /// Replay a remembered manual line for `targetSort`.
    ///
    /// The site is asked for the subject's episode list; the remembered channel
    /// is located by index + name, and the target position is
    /// `episodeIndex + (targetSort - playedAsSort)`. Site episode numbers are
    /// never compared with Bangumi numbers. All failures are reported as
    /// `.miss` so the caller can fall back to normal auto-selection.
    public func replayManual(
        _ memory: ManualSourceMemory,
        targetSort: Double,
        rules: [OnlineSourceRule],
        excluding: Set<String> = [],
        ignoreCooldown: Bool = false
    ) async throws -> ManualReplayResult {
        if !ignoreCooldown, let until = memory.unavailableUntil, until > .now {
            return .miss(ManualReplayMiss(reason: "上次手动线路正在冷却"))
        }
        let sameHost = rules.filter { $0.supported && ManualSourceMemory.host(of: $0) == memory.ruleHost }
        let rule = rules.first { $0.id == memory.ruleID }
            ?? rules.first {
                $0.name == memory.ruleName
                    && ManualSourceMemory.host(of: $0) == memory.ruleHost
            }
            ?? (sameHost.count == 1 ? sameHost[0] : nil)
        guard let rule, rule.supported else { return .miss(ManualReplayMiss(reason: "上次手动线路的数据源已不可用")) }

        if let rev = memory.ruleRevision, rev != rule.cacheIdentity {
            return .miss(ManualReplayMiss(reason: "旧绑定或资源已变化，请重新确认；保留原记忆"))
        }

        // A subscription rename can change the rule id while the remembered
        // site URL is still valid. Rebuild the subject before fetching: the
        // source itself enforces `subject.sourceID == rule.id`.
        let subject = OnlineSourceSubject(
            id: memory.subject.id,
            name: memory.subject.name,
            url: memory.subject.url,
            sourceID: rule.id
        )
        let list: [OnlineSourceEpisode]
        do {
            list = try await onlinePlaybackDeadline(seconds: 5.0) { [self] in
                try await episodes(subject, rule: rule)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return .miss(ManualReplayMiss(reason: "上次手动线路的章节列表暂时取不到", countsAsFailure: true))
        }
        guard !list.isEmpty else { return .miss(ManualReplayMiss(reason: "上次手动线路的章节列表为空", cooldownSeconds: 600)) }
        guard let anchor = memory.anchor, memory.ruleRevision == rule.cacheIdentity else {
            return .miss(ManualReplayMiss(reason: "旧绑定或资源已变化，请重新确认；保留原记忆"))
        }

        let channels = ManualEpisodeLayout.channels(list)
        let channelIndex: Int
        if channels.indices.contains(memory.channelIndex),
           channels[memory.channelIndex].name == memory.channelName {
            channelIndex = memory.channelIndex
        } else {
            return .miss(ManualReplayMiss(reason: "上次手动线路的线路已变化，请重新确认", invalidatesMemory: false))
        }
        let channel = channels[channelIndex]
        let anchorIndex: Int
        if channel.episodes.indices.contains(memory.episodeIndex),
           channel.episodes[memory.episodeIndex].id == anchor.id,
           channel.episodes[memory.episodeIndex].url == anchor.url {
            anchorIndex = memory.episodeIndex
        } else if let relocated = channel.episodes.firstIndex(where: { $0.id == anchor.id && $0.url == anchor.url }) {
            anchorIndex = relocated
        } else {
            return .miss(ManualReplayMiss(reason: "旧绑定或资源已变化，请重新确认；保留原记忆"))
        }

        guard let index = Self.resolveRememberedTargetIndex(
            in: channel.episodes,
            baseIndex: anchorIndex,
            playedAsSort: memory.playedAsSort,
            targetSort: targetSort,
            episodeOffset: memory.episodeOffset
        ), channel.episodes.indices.contains(index) else {
            return .miss(ManualReplayMiss(reason: "上次手动线路没有对应的下一项"))
        }
        let episode = channel.episodes[index]
        let candidate = OnlinePlaybackCandidate(rule: rule, subject: subject, episode: episode)
        guard !excluding.contains(candidate.key) else {
            return .miss(ManualReplayMiss(reason: "上次手动线路本次已失败"))
        }

        do {
            let asset = try await onlinePlaybackDeadline(seconds: 6) { [client] in
                try await client.resolvePlayable(episode, rule: rule, subject: subject)
            }
            let updatedOffset: Double? = memory.episodeOffset ?? {
                guard SourceEpisodeMapper.isRegular(episode), let num = episode.number,
                      abs(targetSort.rounded() - targetSort) < 0.0001,
                      abs(num.rounded() - num) < 0.0001 else { return nil }
                return num - targetSort
            }()
            let updated = ManualSourceMemory(
                subjectID: memory.subjectID,
                ruleID: rule.id,
                ruleHost: ManualSourceMemory.host(of: rule),
                ruleName: rule.name,
                subject: subject,
                channelIndex: channelIndex,
                channelName: channel.name,
                episodeIndex: index,
                playedAsSort: targetSort,
                // Replaying the same remembered line is not a new user choice.
                // Preserve the original timestamp so a genuinely newer pick on
                // another device still wins cross-device selection.
                updatedAt: memory.updatedAt,
                choiceAt: memory.choiceAt,
                consecutiveFailures: 0,
                unavailableUntil: nil,
                revision: memory.revision + 1,
                anchor: episode,
                ruleRevision: rule.cacheIdentity,
                episodeOffset: updatedOffset,
                coordinateSystem: memory.coordinateSystem
            )
            return .hit(OnlinePlaybackResult(candidate: candidate, asset: asset), updated)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return .miss(ManualReplayMiss(reason: "上次手动线路的地址解析失败", countsAsFailure: true))
        }
    }

    private func episodes(_ subject: OnlineSourceSubject, rule: OnlineSourceRule) async throws -> [OnlineSourceEpisode] {
        let key = rule.cacheIdentity + "|" + subject.url.absoluteString
        if let cached = pages[key], Date().timeIntervalSince(cached.date) < 600 { return cached.episodes }
        let list = try await client.episodes(subject, rule: rule)
        try Task.checkCancellation()
        guard !list.isEmpty else { return [] }
        if pages.count >= 20, let oldest = pages.min(by: { $0.value.date < $1.value.date })?.key {
            pages.removeValue(forKey: oldest)
        }
        pages[key] = Cached(date: .now, episodes: list)
        return list
    }

    private struct CandidateBatch: Sendable {
        let matches: [OnlinePlaybackMatch]
        let playable: [OnlinePlaybackCandidate]
        let outcome: SourceSearchOutcome
        let episodesForManual: [OnlineSourceEpisode]
    }

    private struct SubjectCandidate: Sendable {
        let subject: OnlineSourceSubject
        let verdict: SourceTitleVerdict
        let keyword: String
    }

    /// Search first, classify second. Every page found by a short/fallback
    /// keyword is retained; only a definite title plus an exact episode mapping
    /// becomes a playable candidate.
    private func matchCandidates(context: SourceMatchContext, number: Double, rule: OnlineSourceRule,
                                 excluding: Set<String>, onAttempt: AttemptObserver?,
                                 onPartial: (@Sendable ([OnlinePlaybackMatch]) async -> Void)? = nil,
                                 preferredKeyword: String? = nil,
                                 maxKeywords: Int? = nil) async throws -> CandidateBatch {
        let matcher = SourceTitleMatcher(context: context)
        let plan = SourceSearchPlan(context: context)
        let keywords = plan.keywords(for: rule, preferred: preferredKeyword)
        var seenSubjects = Set<String>()
        var subjects: [SubjectCandidate] = []
        var searchErrors: [String] = []
        var rateLimited = false
        var searchedKeywords = 0
        var definiteFound = false
        var matchedKeyword: String?

        for keyword in keywords.prefix(maxKeywords ?? keywords.count) {
            try Task.checkCancellation()
            do {
                let searchKey = rule.cacheIdentity + "|" + keyword.lowercased()
                let results: [OnlineSourceSubject]
                if let cached = subjectSearchCache[searchKey], Date().timeIntervalSince(cached.date) < 600 {
                    results = cached.results
                } else {
                    let fetched = try await client.search(keyword, rule: rule)
                    if subjectSearchCache.count >= 40,
                       let oldest = subjectSearchCache.min(by: { $0.value.date < $1.value.date })?.key {
                        subjectSearchCache.removeValue(forKey: oldest)
                    }
                    if !fetched.isEmpty { subjectSearchCache[searchKey] = CachedSubjectSearch(date: .now, results: fetched) }
                    results = fetched
                }
                searchedKeywords += 1
                await onAttempt?(rule.id, .search, true, nil)
                for subject in results where seenSubjects.insert(subject.url.absoluteString).inserted {
                    let verdict = matcher.identify(subject.name, aliases: subject.aliases ?? [])
                    subjects.append(SubjectCandidate(subject: subject, verdict: verdict, keyword: keyword))
                    if verdict.confidence == .definite {
                        definiteFound = true
                        if matchedKeyword == nil { matchedKeyword = keyword }
                    }
                }
            } catch is CancellationError { throw CancellationError() }
            catch {
                try Task.checkCancellation()
                searchedKeywords += 1
                if (error as? DirectServiceError)?.status == 429 { rateLimited = true }
                searchErrors.append(Self.short(error.localizedDescription))
                await onAttempt?(rule.id, .search, false, nil)
            }
            await onPartial?(subjects.map {
                OnlinePlaybackMatch(rule: rule, subject: $0.subject, titleVerdict: $0.verdict,
                                    episodeMapping: .init(), episodes: [], searchKeyword: $0.keyword, pageAttempted: false)
            })
            if definiteFound { break }
        }

        guard !subjects.isEmpty else {
            let status: EpisodeSourceStatus = rateLimited
                ? .rateLimited
                : (searchErrors.isEmpty ? .noSearchResults : .searchFailed)
            let detail: String
            if rateLimited {
                detail = "站点请求受限（HTTP 429），稍后重试"
            } else if searchErrors.isEmpty {
                detail = "\(keywords.count) 个搜索词均无结果"
            } else if searchedKeywords == searchErrors.count {
                detail = searchErrors.first ?? "搜索请求失败"
            } else {
                detail = "部分搜索失败：\(searchErrors.first ?? "页面解析失败")"
            }
            return CandidateBatch(matches: [], playable: [],
                                  outcome: SourceSearchOutcome(ruleID: rule.id, ruleName: rule.name, status: status,
                                                               detail: detail, keywordCount: searchedKeywords),
                                  episodesForManual: [])
        }

        // Multiple different pages with the same normalized title are a user
        // choice, not a reason to abandon the whole source.
        var nameCounts: [String: Int] = [:]
        for candidate in subjects where candidate.verdict.confidence == .definite {
            nameCounts[SourceTitleText.normalized(candidate.subject.name), default: 0] += 1
        }
        let ambiguousNames = Set(nameCounts.filter { $0.value > 1 }.keys)

        var matches: [OnlinePlaybackMatch] = []
        var playable: [OnlinePlaybackCandidate] = []
        var pageErrors = 0
        var ambiguousCount = 0
        var fetchBudget = 4
        let ordered = subjects.sorted {
            let left = Self.verdictRank($0.verdict.confidence), right = Self.verdictRank($1.verdict.confidence)
            if left != right { return left < right }
            return $0.subject.name.count < $1.subject.name.count
        }

        for candidate in ordered {
            let normalizedName = SourceTitleText.normalized(candidate.subject.name)
            let ambiguous = candidate.verdict.confidence == .definite && ambiguousNames.contains(normalizedName)
            if ambiguous { ambiguousCount += 1 }
            var siteEpisodes: [OnlineSourceEpisode] = []
            var mapping = SourceEpisodeMappingResult()
            var attempted = false
            var pageError: String?
            // Conflicts are retained for the manual menu without spending a
            // page request; the manual menu loads them on demand.
            if candidate.verdict.confidence != .conflict, !ambiguous, fetchBudget > 0 {
                attempted = true
                fetchBudget -= 1
                do {
                    siteEpisodes = try await episodes(candidate.subject, rule: rule)
                    await onAttempt?(rule.id, .episodes, !siteEpisodes.isEmpty, nil)
                    mapping = SourceEpisodeMapper().map(siteEpisodes, context: context, verdict: candidate.verdict)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    try Task.checkCancellation()
                    pageErrors += 1
                    pageError = Self.short(error.localizedDescription)
                    await onAttempt?(rule.id, .episodes, false, nil)
                }
            }
            let match = OnlinePlaybackMatch(rule: rule, subject: candidate.subject, titleVerdict: candidate.verdict,
                                            episodeMapping: mapping, episodes: siteEpisodes,
                                            searchKeyword: candidate.keyword, isAmbiguous: ambiguous,
                                            pageError: pageError, pageAttempted: attempted)
            matches.append(match)
            await onPartial?(matches)
            if candidate.verdict.confidence == .definite, !ambiguous, pageError == nil {
                for selection in mapping.exact.prefix(6) {
                    let playback = OnlinePlaybackCandidate(rule: rule, subject: candidate.subject, episode: selection.episode)
                    if !excluding.contains(playback.key), !playable.contains(where: { $0.key == playback.key }) {
                        playable.append(playback)
                    }
                }
            }
        }

        let episodesForManual = matches.first(where: { !$0.episodes.isEmpty })?.episodes ?? []
        let firstDefinite = matches.first { $0.confidence == .definite && !$0.isAmbiguous && $0.pageError == nil && $0.pageAttempted }
        let firstProbable = matches.first { $0.confidence == .probable && $0.pageError == nil }
        let firstConflict = matches.first { $0.confidence == .conflict }
        let status: EpisodeSourceStatus
        let detail: String
        if !playable.isEmpty {
            status = .ready
            detail = "找到 \(playable.count) 条确定线路"
        } else if ambiguousCount > 0 {
            status = .ambiguous
            detail = "\(ambiguousCount) 个同名作品，请选择正确条目"
        } else if matches.contains(where: { !$0.pageAttempted && $0.confidence == .definite }) {
            status = .ambiguous
            detail = "同名候选较多，部分作品列表尚未读取，可手动打开确认"
        } else if let firstDefinite, !firstDefinite.episodeMapping.exact.isEmpty {
            status = .failed
            detail = "确定候选均已在本次失败中排除"
        } else if let firstDefinite, firstDefinite.episodeMapping.exact.isEmpty,
                  !firstDefinite.episodeMapping.probable.isEmpty {
            status = .episodeUnmapped
            detail = "作品已找到，疑似资源“\(firstDefinite.episodeMapping.probable.first?.episode.title ?? "未命名")”，需人工确认"
        } else if let firstDefinite {
            status = .episodeUnmapped
            let numbering = firstDefinite.episodeMapping.numbering
            detail = numbering.isEmpty ? "作品已找到，但当前集没有可靠对应" : "作品已找到，站点章节：\(numbering)"
        } else if let firstProbable {
            status = .nameNeedsConfirmation
            detail = "候选：\(firstProbable.subject.name) · \(firstProbable.doubt)"
        } else if let firstConflict {
            status = .seasonConflict
            detail = "候选：\(firstConflict.subject.name) · \(firstConflict.doubt)"
        } else if matches.contains(where: { !$0.pageAttempted }) {
            status = .nameNeedsConfirmation
            detail = "部分作品列表尚未读取，可手动打开确认"
        } else if pageErrors > 0 {
            status = .searchFailed
            detail = "章节页读取失败"
        } else if rateLimited {
            status = .rateLimited
            detail = "站点请求受限（HTTP 429），稍后重试"
        } else if !searchErrors.isEmpty {
            status = .searchFailed
            detail = "搜索失败：\(searchErrors.first ?? "页面解析失败")"
        } else {
            status = .noSearchResults
            detail = "\(searchedKeywords) 个搜索词均无结果"
        }
        return CandidateBatch(
            matches: matches,
            playable: playable,
            outcome: SourceSearchOutcome(ruleID: rule.id, ruleName: rule.name, status: status, detail: detail,
                                         searchResultCount: subjects.count, matchCount: matches.count,
                                         keywordCount: searchedKeywords, matchedKeyword: matchedKeyword),
            episodesForManual: episodesForManual
        )
    }

    private static func verdictRank(_ confidence: SourceMatchConfidence) -> Int {
        switch confidence {
        case .definite: 0
        case .probable: 1
        case .conflict: 2
        }
    }

    private static func short(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 60 ? String(trimmed.prefix(60)) + "…" : trimmed
    }
}

func onlinePlaybackDeadline<T: Sendable>(seconds: Double, operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask { try await Task.sleep(for: .seconds(seconds)); throw DirectServiceError("本次找源已超时，可手动选择或重试。", kind: .timeout) }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}
