import Foundation
import DokiCore
import DokiPlayback

/// In-memory only: source URLs and temporary media evidence never persist.
public struct SourceAuditCacheEntry {
    public let checks: [String: EpisodeSourceCheck]
    public let date: Date
    public let rulesSignature: String
}

/// Deep-link or clipboard-initiated subscription waiting for explicit user confirmation.
public struct PendingSourceSubscription: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let url: String
    public let suggestedName: String?

    public init(id: UUID = UUID(), url: String, suggestedName: String? = nil) {
        self.id = id
        self.url = url
        self.suggestedName = suggestedName
    }
}

/// Preview payload returned after fetching & parsing an external subscription URL,
/// shown before the user confirms adding/updating it.
public struct SourceSubscriptionPreview: Sendable {
    public let url: String
    public let suggestedName: String
    public let report: SourceSubscriptionParseReport
    public let platformSupportedCount: Int
    public let alreadySubscribed: Bool

    public init(
        url: String,
        suggestedName: String,
        report: SourceSubscriptionParseReport,
        platformSupportedCount: Int,
        alreadySubscribed: Bool
    ) {
        self.url = url
        self.suggestedName = suggestedName
        self.report = report
        self.platformSupportedCount = platformSupportedCount
        self.alreadySubscribed = alreadySubscribed
    }
}

public extension AppModel {
    private static let subscriptionsDefaultsKey = "doki.source.subscriptions.v1"
    private static let dismissedDefaultSubscriptionKey = "doki.source.dismissed-default-sub.v1"
    private static let legacySubscriptionDefaultsKey = "doki.maintained.subscription"
    private static let subscriptionAutoRefreshInterval: TimeInterval = 6 * 3600

    static func subscriptionCacheKey(_ id: String) -> String {
        "sub-rules-\(id)"
    }

    var needsSourceSubscriptionSetup: Bool {
        onlineRules.isEmpty && sourceSubscriptions.isEmpty
    }

    var hasDismissedBuiltInDefaultSubscription: Bool {
        guard let builtInURL = activeBuiltInConfig.defaultSourceSubscriptionURL else { return false }
        let alreadyPresent = sourceSubscriptions.contains { $0.url == builtInURL }
        return !alreadyPresent
    }

    static func sourceAuditHasBuffer(bufferedAhead: Double, mediaTime: Double, progressiveMP4: Bool) -> Bool {
        guard bufferedAhead.isFinite, mediaTime.isFinite else { return false }
        if bufferedAhead >= 5 { return true }
        // Progressive MP4 deliberately asks AVPlayer for a one-second buffer.
        // Wait for established playback and still require real buffered data;
        // elapsed time alone must never authorize a new competing request.
        return progressiveMP4 && mediaTime >= 10 && bufferedAhead >= 1
    }

    /// Loads active subscriptions (including any build-configured default
    /// aggregation link) and merges their cached rules with user custom rules.
    /// Fixture runs opt in explicitly so tests can inspect real rules deterministically.
    func installMaintainedSources(includeFixtures: Bool = false) {
        guard !usesFixtures || includeFixtures else { return }

        // 1. Restore persisted multi-subscription list.
        if let data = defaults.data(forKey: Self.subscriptionsDefaultsKey),
           let stored = try? JSONDecoder().decode([SourceSubscription].self, from: data) {
            sourceSubscriptions = stored
        }

        // 2. One-time migration from legacy single-URL subscription if needed.
        if sourceSubscriptions.isEmpty,
           let legacyRaw = defaults.string(forKey: Self.legacySubscriptionDefaultsKey),
           let legacyURL = SourceSubscriptionURL.validate(legacyRaw) {
            let canonical = legacyURL.absoluteString
            var migrated = SourceSubscription(
                name: SourceSubscriptionURL.defaultDisplayName(for: legacyURL),
                url: canonical,
                enabled: true,
                autoUpdate: true,
                isBuiltInDefault: false
            )
            if let legacyCached = contentStore.read("maintained-rules"),
               let report = try? SourceRuleCatalog.decodeSubscription(legacyCached, fallbackName: migrated.name) {
                migrated.name = report.catalogName ?? migrated.name
                migrated.ruleCount = report.rules.count
                migrated.skippedCount = report.skippedCount
                migrated.skippedSummary = report.skippedSummary
                migrated.lastUpdatedAt = .now
                contentStore.write(
                    SourceRuleCatalog(name: migrated.name, version: 2, rules: report.rules),
                    key: Self.subscriptionCacheKey(migrated.id)
                )
            }
            sourceSubscriptions = [migrated]
            persistSourceSubscriptions(syncRemote: false)
        }

        // 3. Seed build-time default subscription link (allowed for personal / friends / public)
        // unless the user explicitly deleted this exact URL.
        if !usesFixtures,
           let builtInURL = activeBuiltInConfig.defaultSourceSubscriptionURL,
           let parsedBuiltIn = SourceSubscriptionURL.validate(builtInURL) {
            let dismissed = defaults.string(forKey: Self.dismissedDefaultSubscriptionKey)
            let exists = sourceSubscriptions.contains { $0.url == builtInURL }
            if !exists && dismissed != builtInURL {
                let displayName = activeBuiltInConfig.defaultSourceSubscriptionName
                    ?? SourceSubscriptionURL.defaultDisplayName(for: parsedBuiltIn)
                let seeded = SourceSubscription(
                    name: displayName,
                    url: builtInURL,
                    enabled: true,
                    autoUpdate: true,
                    isBuiltInDefault: true
                )
                sourceSubscriptions.insert(seeded, at: 0)
                persistSourceSubscriptions(syncRemote: false)
            }
        }

        rebuildEffectiveOnlineRules()
    }

    func rebuildEffectiveOnlineRules() {
        var rulesBySub: [String: [OnlineSourceRule]] = [:]
        var mergedMaintained: [OnlineSourceRule] = []
        var seenIDs: Set<String> = []

        for sub in sourceSubscriptions {
            var rules: [OnlineSourceRule] = []
            if let cached = contentStore.read(Self.subscriptionCacheKey(sub.id)),
               let report = try? SourceRuleCatalog.decodeSubscription(cached, fallbackName: sub.name) {
                rules = report.rules.filter { $0.isSupported(on: environment.platformID) }
            }
            rulesBySub[sub.id] = rules
            guard sub.enabled else { continue }
            for rule in rules where seenIDs.insert(rule.id).inserted {
                mergedMaintained.append(rule)
            }
        }

        // Fallback for test bundles that explicitly inject a local maintained-sources.json
        // when no external subscriptions are configured. Real production builds ship zero bundled sources.
        if sourceSubscriptions.isEmpty,
           let url = environment.resources.url(forResource: "maintained-sources", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let report = try? SourceRuleCatalog.decodeSubscription(data) {
            for rule in report.rules where rule.isSupported(on: environment.platformID) {
                if seenIDs.insert(rule.id).inserted {
                    mergedMaintained.append(rule)
                }
            }
        }

        subscriptionRulesByID = rulesBySub
        maintainedRules = mergedMaintained

        var combined = mergedMaintained
        for rule in customOnlineRules where rule.isSupported(on: environment.platformID) && seenIDs.insert(rule.id).inserted {
            combined.append(rule)
        }
        onlineRules = combined
    }

    func persistSourceSubscriptions(syncRemote: Bool = true) {
        if let data = try? JSONEncoder().encode(sourceSubscriptions) {
            defaults.set(data, forKey: Self.subscriptionsDefaultsKey)
        }
        guard syncRemote, !applyingRemotePreferences else { return }
        for sub in sourceSubscriptions {
            markPreferenceDirty(kind: .sourceSubscription, recordKey: sub.id)
        }
        scheduleDebouncedPreferenceSync()
    }

    func rules(forSubscription id: String) -> [OnlineSourceRule] {
        subscriptionRulesByID[id] ?? []
    }

    /// Fetches and validates a subscription URL without committing it yet, so UI can show
    /// a preview card (site count, skipped BT/RSS count, site list) before adding.
    func previewSourceSubscription(
        _ rawURL: String,
        preferredName: String? = nil,
        http: DirectHTTP = .init()
    ) async throws -> SourceSubscriptionPreview {
        guard let url = SourceSubscriptionURL.validate(rawURL) else {
            throw DirectServiceError("请输入不含账号凭据或令牌参数的公开 HTTPS 聚合链接。")
        }
        let canonical = url.absoluteString
        let data = try await http.get(url, maxBytes: SourceRuleCatalog.maxSubscriptionBytes, timeout: 10)
        try Task.checkCancellation()
        let fallback = preferredName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultName = (fallback?.isEmpty == false) ? fallback! : SourceSubscriptionURL.defaultDisplayName(for: url)

        let report: SourceSubscriptionParseReport
        if let kazumiEntries = SourceRuleCatalog.detectKazumiIndex(data), !kazumiEntries.isEmpty {
            report = try await fetchKazumiRepositoryIndex(
                entries: kazumiEntries,
                indexURL: url,
                fallbackName: fallback?.isEmpty == false ? fallback! : "Kazumi 规则仓",
                http: http
            )
        } else {
            report = try SourceRuleCatalog.decodeSubscription(data, fallbackName: defaultName)
        }

        let platformSupportedCount = report.rules.filter { $0.isSupported(on: environment.platformID) }.count
        let already = sourceSubscriptions.contains { $0.url == canonical || $0.id == SourceSubscriptionURL.stableID(for: canonical) }
        return SourceSubscriptionPreview(
            url: canonical,
            suggestedName: report.catalogName ?? defaultName,
            report: report,
            platformSupportedCount: platformSupportedCount,
            alreadySubscribed: already
        )
    }

    private func fetchKazumiRepositoryIndex(
        entries: [KazumiIndexEntry],
        indexURL: URL,
        fallbackName: String,
        http: DirectHTTP
    ) async throws -> SourceSubscriptionParseReport {
        let baseDir = indexURL.deletingLastPathComponent()
        let bounded = Array(entries.prefix(50))
        var rules: [OnlineSourceRule] = []
        var seenIDs: Set<String> = []
        var skippedUnsupported = 0
        var skippedDuplicate = 0

        // Fetch in bounded batches of 4 to stay polite and fast.
        var offset = 0
        while offset < bounded.count {
            try Task.checkCancellation()
            let batch = Array(bounded[offset..<min(offset + 4, bounded.count)])
            offset += batch.count
            let batchResults: [OnlineSourceRule?] = await withTaskGroup(of: (Int, OnlineSourceRule?).self) { group in
                for (idx, entry) in batch.enumerated() {
                    group.addTask {
                        let ruleURL = baseDir.appendingPathComponent("\(entry.name).json")
                        guard let ruleData = try? await http.get(ruleURL, maxBytes: 256 * 1024, timeout: 6) else {
                            return (idx, nil)
                        }
                        return (idx, SourceRuleCatalog.decodeKazumiRule(ruleData))
                    }
                }
                var ordered = [OnlineSourceRule?](repeating: nil, count: batch.count)
                for await (idx, rule) in group {
                    ordered[idx] = rule
                }
                return ordered
            }
            for rule in batchResults {
                guard let rule else {
                    skippedUnsupported += 1
                    continue
                }
                if seenIDs.insert(rule.id).inserted {
                    rules.append(rule)
                } else {
                    skippedDuplicate += 1
                }
            }
        }

        let report = SourceSubscriptionParseReport(
            catalogName: fallbackName,
            rules: rules,
            totalEntries: bounded.count,
            skippedUnsupportedFormat: skippedUnsupported,
            skippedDuplicate: skippedDuplicate
        )
        guard !rules.isEmpty else {
            throw DirectServiceError("Kazumi 规则仓中未能加载到可用在线规则（共尝试 \(bounded.count) 项）。")
        }
        return report
    }

    /// Commits a previously previewed subscription into local persistence, cache, and SyncServer.
    @discardableResult
    func commitSourceSubscription(
        _ preview: SourceSubscriptionPreview,
        customName: String? = nil
    ) -> SourceSubscription {
        let trimmedCustom = customName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = (trimmedCustom?.isEmpty == false) ? trimmedCustom! : preview.suggestedName
        let subID = SourceSubscriptionURL.stableID(for: preview.url)
        let isBuiltIn = activeBuiltInConfig.defaultSourceSubscriptionURL == preview.url

        let subscription: SourceSubscription
        if let index = sourceSubscriptions.firstIndex(where: { $0.id == subID || $0.url == preview.url }) {
            var existing = sourceSubscriptions[index]
            existing.name = (trimmedCustom?.isEmpty == false) ? trimmedCustom! : (existing.name.isEmpty ? finalName : existing.name)
            existing.url = preview.url
            existing.enabled = true
            existing.lastUpdatedAt = .now
            existing.lastError = nil
            existing.ruleCount = preview.report.rules.count
            existing.skippedCount = preview.report.skippedCount
            existing.skippedSummary = preview.report.skippedSummary
            sourceSubscriptions[index] = existing
            subscription = existing
        } else {
            let created = SourceSubscription(
                id: subID,
                name: finalName,
                url: preview.url,
                enabled: true,
                autoUpdate: true,
                isBuiltInDefault: isBuiltIn,
                addedAt: .now,
                lastUpdatedAt: .now,
                lastError: nil,
                ruleCount: preview.report.rules.count,
                skippedCount: preview.report.skippedCount,
                skippedSummary: preview.report.skippedSummary
            )
            sourceSubscriptions.append(created)
            subscription = created
        }

        if isBuiltIn {
            defaults.removeObject(forKey: Self.dismissedDefaultSubscriptionKey)
        }
        contentStore.write(
            SourceRuleCatalog(name: subscription.name, version: 2, rules: preview.report.rules),
            key: Self.subscriptionCacheKey(subscription.id)
        )
        persistSourceSubscriptions(syncRemote: true)
        rebuildEffectiveOnlineRules()
        refreshCurrentSourceAudit()
        return subscription
    }

    @discardableResult
    func addOrUpdateSourceSubscription(
        _ rawURL: String,
        customName: String? = nil,
        http: DirectHTTP = .init()
    ) async throws -> SourceSubscription {
        let preview = try await previewSourceSubscription(rawURL, preferredName: customName, http: http)
        try Task.checkCancellation()
        return commitSourceSubscription(preview, customName: customName)
    }

    @discardableResult
    func refreshSourceSubscription(id: String, http: DirectHTTP = .init()) async throws -> SourceSubscription {
        guard let index = sourceSubscriptions.firstIndex(where: { $0.id == id }) else {
            throw DirectServiceError("找不到该片源订阅。")
        }
        let target = sourceSubscriptions[index]
        do {
            let preview = try await previewSourceSubscription(target.url, preferredName: target.name, http: http)
            try Task.checkCancellation()
            guard let liveIndex = sourceSubscriptions.firstIndex(where: { $0.id == id }) else {
                throw DirectServiceError("该片源订阅已被移除。")
            }
            var updated = sourceSubscriptions[liveIndex]
            if updated.name.isEmpty || updated.name == SourceSubscriptionURL.defaultDisplayName(for: URL(string: updated.url) ?? URL(string: "https://example.com")!) {
                updated.name = preview.suggestedName
            }
            updated.lastUpdatedAt = .now
            updated.lastError = nil
            updated.ruleCount = preview.report.rules.count
            updated.skippedCount = preview.report.skippedCount
            updated.skippedSummary = preview.report.skippedSummary
            sourceSubscriptions[liveIndex] = updated
            contentStore.write(
                SourceRuleCatalog(name: updated.name, version: 2, rules: preview.report.rules),
                key: Self.subscriptionCacheKey(updated.id)
            )
            persistSourceSubscriptions(syncRemote: false)
            rebuildEffectiveOnlineRules()
            refreshCurrentSourceAudit()
            return updated
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let liveIndex = sourceSubscriptions.firstIndex(where: { $0.id == id }) {
                sourceSubscriptions[liveIndex].lastError = (error as? any LocalizedError)?.errorDescription ?? error.localizedDescription
                persistSourceSubscriptions(syncRemote: false)
            }
            throw error
        }
    }

    @discardableResult
    func refreshAllSourceSubscriptions(http: DirectHTTP = .init()) async -> (updated: Int, failed: Int) {
        guard !isRefreshingSourceSubscriptions else { return (0, 0) }
        isRefreshingSourceSubscriptions = true
        defer { isRefreshingSourceSubscriptions = false }
        let ids = sourceSubscriptions.filter(\.enabled).map(\.id)
        var updated = 0
        var failed = 0
        for id in ids {
            if Task.isCancelled { break }
            do {
                _ = try await refreshSourceSubscription(id: id, http: http)
                updated += 1
            } catch is CancellationError {
                break
            } catch {
                failed += 1
            }
        }
        return (updated, failed)
    }

    func refreshPendingOrStaleSubscriptionsIfNeeded(http: DirectHTTP = .init()) async {
        guard !usesFixtures, !isRefreshingSourceSubscriptions else { return }
        let now = Date()
        let candidates = sourceSubscriptions.filter { sub in
            guard sub.enabled else { return false }
            let hasCache = contentStore.read(Self.subscriptionCacheKey(sub.id)) != nil
            if !hasCache || sub.lastUpdatedAt == nil { return true }
            guard sub.autoUpdate, let last = sub.lastUpdatedAt else { return false }
            return now.timeIntervalSince(last) >= Self.subscriptionAutoRefreshInterval
        }.map(\.id)
        guard !candidates.isEmpty else { return }
        isRefreshingSourceSubscriptions = true
        defer { isRefreshingSourceSubscriptions = false }
        for id in candidates {
            if Task.isCancelled { break }
            _ = try? await refreshSourceSubscription(id: id, http: http)
        }
    }

    func setSourceSubscription(id: String, enabled: Bool) {
        guard let index = sourceSubscriptions.firstIndex(where: { $0.id == id }),
              sourceSubscriptions[index].enabled != enabled else { return }
        sourceSubscriptions[index].enabled = enabled
        persistSourceSubscriptions(syncRemote: true)
        rebuildEffectiveOnlineRules()
        refreshCurrentSourceAudit()
    }

    func renameSourceSubscription(id: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = sourceSubscriptions.firstIndex(where: { $0.id == id }),
              sourceSubscriptions[index].name != trimmed else { return }
        sourceSubscriptions[index].name = trimmed
        persistSourceSubscriptions(syncRemote: true)
    }

    func removeSourceSubscription(id: String) {
        guard let index = sourceSubscriptions.firstIndex(where: { $0.id == id }) else { return }
        let removed = sourceSubscriptions.remove(at: index)
        contentStore.remove(Self.subscriptionCacheKey(removed.id))
        if removed.isBuiltInDefault || removed.url == activeBuiltInConfig.defaultSourceSubscriptionURL {
            defaults.set(removed.url, forKey: Self.dismissedDefaultSubscriptionKey)
        }
        if defaults.string(forKey: Self.legacySubscriptionDefaultsKey) == removed.url {
            defaults.removeObject(forKey: Self.legacySubscriptionDefaultsKey)
            contentStore.remove("maintained-rules")
        }
        persistSourceSubscriptions(syncRemote: false)
        if !applyingRemotePreferences {
            markPreferenceDeleted(kind: .sourceSubscription, recordKey: removed.id)
            scheduleDebouncedPreferenceSync()
        }
        rebuildEffectiveOnlineRules()
        refreshCurrentSourceAudit()
    }

    @discardableResult
    func restoreBuiltInDefaultSubscriptionIfAvailable() -> Bool {
        guard let builtInURL = activeBuiltInConfig.defaultSourceSubscriptionURL,
              let parsed = SourceSubscriptionURL.validate(builtInURL) else { return false }
        defaults.removeObject(forKey: Self.dismissedDefaultSubscriptionKey)
        if let existingIdx = sourceSubscriptions.firstIndex(where: { $0.url == builtInURL }) {
            sourceSubscriptions[existingIdx].enabled = true
        } else {
            let seeded = SourceSubscription(
                name: activeBuiltInConfig.defaultSourceSubscriptionName
                    ?? SourceSubscriptionURL.defaultDisplayName(for: parsed),
                url: builtInURL,
                enabled: true,
                autoUpdate: true,
                isBuiltInDefault: true
            )
            sourceSubscriptions.insert(seeded, at: 0)
        }
        persistSourceSubscriptions(syncRemote: true)
        rebuildEffectiveOnlineRules()
        return true
    }

    /// Legacy single-URL helper kept for backward compatibility with older call sites & tests.
    func updateMaintainedSubscription(_ input: String, http: DirectHTTP = .init()) async throws {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty {
            let previous = defaults.string(forKey: Self.legacySubscriptionDefaultsKey)
            defaults.removeObject(forKey: Self.legacySubscriptionDefaultsKey)
            contentStore.remove("maintained-rules")
            if let previous,
               let match = sourceSubscriptions.first(where: { $0.url == previous }) {
                removeSourceSubscription(id: match.id)
            } else {
                installMaintainedSources()
                refreshCurrentSourceAudit()
            }
            return
        }
        guard SourceSubscriptionURL.validate(raw) != nil else {
            throw DirectServiceError("请输入不含令牌或账号凭据的公开 HTTPS 规则文件地址。")
        }
        let preview = try await previewSourceSubscription(raw, http: http)
        try Task.checkCancellation()
        _ = commitSourceSubscription(preview)
        defaults.set(preview.url, forKey: Self.legacySubscriptionDefaultsKey)
        contentStore.write(
            SourceRuleCatalog(name: preview.suggestedName, version: 1, rules: preview.report.rules),
            key: "maintained-rules"
        )
    }
    private func refreshCurrentSourceAudit() {
        stopSourceAudit()
        if let route = playerRoute, let subject = subject(id: route.subjectID), let episode = episode(id: route.episodeID) {
            startSourceAudit(subject: subject, episode: episode, force: true)
        }
    }

    var sourceAuditProgress: String {
        let enabledIDs = Set(onlineRules.filter { $0.supported && isOnlineRuleEnabled($0.id) }.map(\.id))
        guard sourceAuditKey != nil else {
            return "可用 0 · 已测 0/\(enabledIDs.count)"
        }
        let done = enabledIDs.filter { id in
            guard let status = episodeSourceChecks[id]?.status else { return false }
            return status != .checking && status != .untested
        }.count
        let available = enabledIDs.filter { id in
            episodeSourceChecks[id]?.status.group == 0
        }.count
        let total = max(enabledIDs.count, sourceAuditRuleCount, done)
        return "可用 \(available) · 已测 \(done)/\(total)" + (sourceAuditRunning ? " · 检测中" : "")
    }
    func pauseSourceAudit() {
        guard sourceAuditTask != nil || sourceAuditPriorityRequested else { return }
        let interrupted = sourceAuditRunning
        sourceAuditPriorityRequested = false
        sourceAuditGeneration = UUID()
        sourceAuditTask?.cancel(); sourceAuditTask = nil
        sourceAuditRunning = false
        var reverted = false
        for (id, check) in episodeSourceChecks where check.status == .checking {
            episodeSourceChecks[id] = .init(
                ruleID: check.ruleID,
                status: .untested,
                reason: "",
                probe: check.probe,
                candidate: check.candidate,
                episodes: check.episodes,
                matches: check.matches
            )
            reverted = true
        }
        if interrupted, let key = sourceAuditKey {
            // Keep completed results and revert in-flight `.checking` entries so
            // paused menus do not appear stuck; `.distantPast` allows resuming.
            sourceAuditCache[key] = SourceAuditCacheEntry(checks: episodeSourceChecks,
                date: .distantPast, rulesSignature: sourceAuditRulesSignature)
        }
        if reverted || interrupted {
            sourceQualityRevision &+= 1
        }
    }
    func stopSourceAudit() {
        sourceAuditPriorityRequested = false
        sourceAuditGeneration = UUID()
        sourceAuditTask?.cancel(); sourceAuditTask = nil
        sourceAuditRunning = false; sourceAuditKey = nil
        sourceAuditRuleCount = 0
        if !episodeSourceChecks.isEmpty {
            episodeSourceChecks = [:]
        }
    }

    private static let retryableAuditCooldown: TimeInterval = 15

    private static func isTerminalAuditStatus(_ status: EpisodeSourceStatus) -> Bool {
        status != .untested && status != .checking
    }

    private static func isRetryableAuditStatus(_ status: EpisodeSourceStatus) -> Bool {
        status == .timedOut || status == .rateLimited
    }

    private static func shouldRetryCheck(
        _ check: EpisodeSourceCheck?,
        allowRetryable: Bool,
        now: Date = .now
    ) -> Bool {
        guard let check else { return true }
        if !isTerminalAuditStatus(check.status) { return true }
        guard allowRetryable, isRetryableAuditStatus(check.status) else { return false }
        return now.timeIntervalSince(check.checkedAt) >= retryableAuditCooldown
    }

    func sourceAuditMatchesEpisode(_ episodeID: String) -> Bool {
        guard !episodeID.isEmpty, let key = sourceAuditKey else { return false }
        let parts = key.split(separator: "|", omittingEmptySubsequences: false)
        return parts.count >= 2 && parts[1] == episodeID
    }

    /// Synchronizes passive network eligibility with current playback buffer
    /// state and starts or resumes any pending audit when eligible.
    func syncSourceAuditNetworkAccess(
        allowed: Bool,
        subject: Subject?,
        episode: Episode?,
        startIfEligible: Bool = true
    ) {
        if sourceAuditMayUseNetwork != allowed {
            sourceAuditMayUseNetwork = allowed
        }
        guard startIfEligible, allowed, !usesFixtures, let subject, let episode else { return }
        ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true)
    }

    /// Releases user-driven menu/drawer priority and restores passive network
    /// permission strictly to the current playback buffer eligibility.
    func releaseSourceAuditPriority(
        networkAllowed: Bool,
        subject: Subject?,
        episode: Episode?
    ) {
        sourceAuditPriorityRequested = false
        sourceAuditMayUseNetwork = networkAllowed
        if networkAllowed, !usesFixtures, let subject, let episode {
            ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true)
        }
    }

    private var sourceAuditRulesSignature: String {
        sourceRulesSignature
    }

    private func normalizedSourceChecks(_ checks: [String: EpisodeSourceCheck]) -> [String: EpisodeSourceCheck] {
        var result: [String: EpisodeSourceCheck] = [:]
        for rule in onlineRules {
            if !rule.supported {
                result[rule.id] = .init(ruleID: rule.id, status: .unsupported)
            } else if !isOnlineRuleEnabled(rule.id) {
                result[rule.id] = .init(ruleID: rule.id, status: .disabled)
            } else if let existing = checks[rule.id] {
                if existing.status == .checking {
                    result[rule.id] = .init(
                        ruleID: rule.id,
                        status: .untested,
                        reason: "",
                        probe: existing.probe,
                        candidate: existing.candidate,
                        episodes: existing.episodes,
                        matches: existing.matches
                    )
                } else {
                    result[rule.id] = existing
                }
            } else {
                result[rule.id] = .init(ruleID: rule.id, status: .untested)
            }
        }
        return result
    }

    private func pruneSourceAuditCache() {
        guard sourceAuditCache.count > 12 else { return }
        let stale = sourceAuditCache.sorted { $0.value.date < $1.value.date }
            .prefix(sourceAuditCache.count - 12)
            .map(\.key)
        for key in stale { sourceAuditCache.removeValue(forKey: key) }
    }

    private static func sourceAuditKey(subjectID: String, episodeID: String, sort: Double) -> String {
        let sortText = String(format: "%.4g", sort)
        return subjectID + "|" + episodeID + "|" + sortText
    }

    func ensureSourceAuditStarted(subject: Subject, episode: Episode, allowNetwork: Bool, prioritize: Bool = false) {
        guard !usesFixtures else { return }
        if allowNetwork { sourceAuditMayUseNetwork = true }
        if prioritize { sourceAuditPriorityRequested = true }
        let key = Self.sourceAuditKey(subjectID: subject.id, episodeID: episode.id, sort: episode.sort)
        if sourceAuditKey == key {
            if sourceAuditRunning { return }
            let now = Date()
            let hasPending = onlineRules.contains { rule in
                guard rule.supported, isOnlineRuleEnabled(rule.id) else { return false }
                return Self.shouldRetryCheck(episodeSourceChecks[rule.id], allowRetryable: prioritize, now: now)
            }
            if !hasPending { return }
        }
        startSourceAudit(subject: subject, episode: episode, force: false, prioritize: prioritize, retryTimedOut: prioritize)
    }

    func startSourceAudit(
        subject: Subject,
        episode: Episode,
        force: Bool = false,
        prioritize: Bool = false,
        retryTimedOut: Bool = false
    ) {
        guard !usesFixtures else { return }
        #if DEBUG
        if !prioritize, !sourceAuditPriorityRequested,
           ProcessInfo.processInfo.arguments.contains("--profile-disable-background-source-checks") { return }
        #endif
        let key = Self.sourceAuditKey(subjectID: subject.id, episodeID: episode.id, sort: episode.sort)
        let signature = sourceAuditRulesSignature
        let previousKey = sourceAuditKey
        let previousChecks = episodeSourceChecks
        let cached = sourceAuditCache[key]
        let cachedMatches = cached?.rulesSignature == signature
        let sameEpisode = previousKey == key
        let allowRetryable = retryTimedOut || !sameEpisode
        let now = Date()
        let hasPendingEnabled: Bool = {
            let enabled = onlineRules.filter { $0.supported && isOnlineRuleEnabled($0.id) }
            let checks = sameEpisode ? previousChecks : (cachedMatches ? (cached?.checks ?? [:]) : [:])
            return enabled.contains { rule in
                Self.shouldRetryCheck(checks[rule.id], allowRetryable: allowRetryable, now: now)
            }
        }()
        let freshCache = !hasPendingEnabled && cachedMatches && cached.map { now.timeIntervalSince($0.date) < 600 } == true

        if !force, sameEpisode {
            if sourceAuditRunning {
                if prioritize { sourceAuditPriorityRequested = true }
                return
            }
            if freshCache { return }
        }

        stopSourceAudit()
        if prioritize { sourceAuditPriorityRequested = true }
        sourceAuditKey = key
        let enabledRules = onlineRules.filter { $0.supported && isOnlineRuleEnabled($0.id) }
        sourceAuditRuleCount = enabledRules.count
        var base: [String: EpisodeSourceCheck] = [:]
        if !force, cachedMatches, let cached { base = cached.checks }
        if sameEpisode {
            for (id, check) in previousChecks {
                if check.status == .played {
                    if base[id]?.status != .played { base[id] = check }
                } else if base[id] == nil {
                    base[id] = check
                }
            }
        }
        if !force {
            seedChecksFromEpisodeDiscovery(into: &base, enabledRules: enabledRules, episode: episode)
            if let failedRules = episodeFailedRuleIDs[episode.id] {
                for ruleID in failedRules where base[ruleID]?.status != .played {
                    let prev = base[ruleID]
                    base[ruleID] = .init(
                        ruleID: ruleID,
                        status: .failed,
                        reason: prev?.reason.isEmpty == false ? (prev?.reason ?? "实播失败，请换源") : "实播失败，请换源",
                        probe: prev?.probe,
                        candidate: prev?.candidate,
                        episodes: prev?.episodes ?? [],
                        matches: prev?.matches ?? []
                    )
                }
            }
        }
        seedActivePlayingRule(into: &base, episode: episode)

        var normalized = normalizedSourceChecks(base)
        let currentRuleID: String? = {
            guard playerRoute?.episodeID == episode.id,
                  let routeID = activePlaybackRouteID,
                  let origin = directPlaybackOrigins[routeID],
                  !origin.playbackFailed else { return nil }
            return origin.rule.id
        }()
        if !force, allowRetryable {
            for rule in enabledRules where rule.id != currentRuleID {
                if let existing = normalized[rule.id],
                   Self.isRetryableAuditStatus(existing.status),
                   now.timeIntervalSince(existing.checkedAt) >= Self.retryableAuditCooldown {
                    normalized[rule.id] = .init(
                        ruleID: existing.ruleID,
                        status: .untested,
                        reason: "",
                        probe: existing.probe,
                        candidate: existing.candidate,
                        episodes: existing.episodes,
                        matches: existing.matches,
                        checkedAt: existing.checkedAt
                    )
                }
            }
        }
        episodeSourceChecks = normalized
        if !force, freshCache {
            sourceQualityRevision &+= 1
            return
        }

        let rules = enabledRules.filter { rule in
            guard rule.id != currentRuleID else { return false }
            if !force, let status = episodeSourceChecks[rule.id]?.status, Self.isTerminalAuditStatus(status) {
                return false
            }
            return true
        }.sorted {
            let leftWebKit = $0.mayUseWebKit ? 1 : 0, rightWebKit = $1.mayUseWebKit ? 1 : 0
            if leftWebKit != rightWebKit { return leftWebKit < rightWebKit }
            let left = $0.stableID != nil ? 0 : 1, right = $1.stableID != nil ? 0 : 1
            if left != right { return left < right }
            return (sourceHealth[$0.id]?.qualityScore() ?? 0) > (sourceHealth[$1.id]?.qualityScore() ?? 0)
        }
        guard !rules.isEmpty else {
            sourceAuditRunning = false
            sourceAuditCache[key] = SourceAuditCacheEntry(
                checks: episodeSourceChecks, date: .now, rulesSignature: signature
            )
            pruneSourceAuditCache()
            sourceQualityRevision &+= 1
            return
        }

        let generation = sourceAuditGeneration
        sourceAuditRunning = true
        sourceQualityRevision &+= 1
        let keywordHints = preferredSourceKeywords(ruleIDs: rules.map(\.id), subjectID: subject.id)
        let preferences = sourceSelectionPreferences
        sourceAuditTask = Task(priority: .background) { [weak self, playbackCoordinator] in
            guard let self else { return }
            let interval = DokiPerformance.signposter.beginInterval("Check alternate sources", id: DokiPerformance.signposter.makeSignpostID())
            defer {
                DokiPerformance.signposter.endInterval("Check alternate sources", interval)
                if sourceAuditGeneration == generation {
                    sourceAuditRunning = false
                    sourceAuditPriorityRequested = false
                    for (id, check) in episodeSourceChecks where check.status == .checking {
                        episodeSourceChecks[id] = .init(
                            ruleID: check.ruleID, status: .untested, reason: "",
                            probe: check.probe, candidate: check.candidate,
                            episodes: check.episodes, matches: check.matches
                        )
                    }
                    let incomplete = onlineRules.contains { rule in
                        guard rule.supported, isOnlineRuleEnabled(rule.id) else { return false }
                        let st = episodeSourceChecks[rule.id]?.status ?? .untested
                        return st == .untested || st == .checking
                    }
                    sourceAuditCache[key] = SourceAuditCacheEntry(
                        checks: episodeSourceChecks,
                        date: incomplete ? .distantPast : .now,
                        rulesSignature: signature
                    )
                    pruneSourceAuditCache()
                    sourceQualityRevision &+= 1
                }
            }
            do {
                await self.ensureSourceSeriesHints(for: subject)
                try Task.checkCancellation()
                try await playbackCoordinator.scan(
                    titles: [subject.title, subject.originalTitle],
                    number: episode.sort,
                    rules: rules,
                    context: sourceMatchContext(for: subject, episode: episode),
                    permit: { [weak self] in await self?.sourceAuditPermitted(generation) ?? false },
                    options: OnlinePlaybackCoordinator.ScanOptions(
                        keywordHints: keywordHints,
                        selectionPreferences: preferences
                    ),
                    onUpdate: { [weak self] check in await self?.publishSourceCheck(check, generation: generation) }
                )
            } catch is CancellationError { } catch { }
        }
    }

    private func seedChecksFromEpisodeDiscovery(
        into base: inout [String: EpisodeSourceCheck],
        enabledRules: [OnlineSourceRule],
        episode: Episode
    ) {
        let epMatches = playbackMatchEpisodeID == episode.id ? playbackMatches : []
        for rule in enabledRules {
            let existingStatus = base[rule.id]?.status ?? .untested
            guard !Self.isTerminalAuditStatus(existingStatus) else { continue }
            guard let outcome = sourceSearchOutcome(for: rule.id, episodeID: episode.id),
                  Self.isTerminalAuditStatus(outcome.status) else { continue }
            // Never lock in transient race/timeout failures from the initial
            // multi-station playback search; let the calmer background audit
            // verify those stations cleanly.
            if outcome.status == .timedOut || outcome.status == .rateLimited || outcome.status == .searchFailed {
                continue
            }
            let ruleMatches = epMatches.filter { $0.rule.id == rule.id }
            let candidate = playbackMatchEpisodeID == episode.id
                ? playbackCandidates.first { $0.rule.id == rule.id }
                : nil
            if outcome.status == .sampled && candidate == nil {
                // Keep `.untested` if the playable candidate wasn't retained, so scan fills it.
                continue
            }
            let episodes = candidate.flatMap { cand in
                ruleMatches.first(where: { $0.subject == cand.subject })?.episodes
            } ?? ruleMatches.first(where: { !$0.episodes.isEmpty })?.episodes ?? []
            base[rule.id] = .init(
                ruleID: rule.id,
                status: outcome.status,
                reason: outcome.summary,
                probe: nil,
                candidate: candidate,
                episodes: episodes,
                matches: ruleMatches
            )
        }
    }

    private func seedActivePlayingRule(into base: inout [String: EpisodeSourceCheck], episode: Episode) {
        guard playerRoute?.episodeID == episode.id,
              let routeID = activePlaybackRouteID,
              let origin = directPlaybackOrigins[routeID] else { return }
        let existing = base[origin.rule.id]
        if existing?.status == .played { return }
        let routeFailed = origin.playbackFailed
            || episodeFailedRuleIDs[episode.id]?.contains(origin.rule.id) == true
            || existing?.status == .failed
        let boundSubject = origin.candidate?.subject
            ?? sourceBindings[episode.id].flatMap { $0.ruleID == origin.rule.id ? $0.subject : nil }
        let candidate = origin.candidate
            ?? boundSubject.map { OnlinePlaybackCandidate(rule: origin.rule, subject: $0, episode: origin.episode) }
        guard candidate != nil || existing?.candidate != nil else {
            if routeFailed {
                base[origin.rule.id] = .init(
                    ruleID: origin.rule.id,
                    status: .failed,
                    reason: existing?.reason.isEmpty == false ? (existing?.reason ?? "实播失败，请换源") : "实播失败，请换源",
                    probe: existing?.probe,
                    candidate: existing?.candidate,
                    episodes: existing?.episodes ?? [origin.episode],
                    matches: existing?.matches ?? []
                )
            }
            return
        }
        let ruleMatches = (existing?.matches.isEmpty == false)
            ? (existing?.matches ?? [])
            : (playbackMatchEpisodeID == episode.id ? playbackMatches.filter { $0.rule.id == origin.rule.id } : [])
        let episodes = (existing?.episodes.isEmpty == false)
            ? (existing?.episodes ?? [])
            : (ruleMatches.first(where: { $0.subject == candidate?.subject })?.episodes ?? [origin.episode])
        base[origin.rule.id] = .init(
            ruleID: origin.rule.id,
            status: routeFailed ? .failed : (origin.playbackConfirmed ? .played : .ready),
            reason: routeFailed ? (existing?.reason.isEmpty == false ? (existing?.reason ?? "实播失败，请换源") : "实播失败，请换源") : (existing?.reason ?? ""),
            probe: existing?.probe ?? sourceHealth[origin.rule.id]?.lastProbe,
            candidate: candidate ?? existing?.candidate,
            episodes: episodes,
            matches: ruleMatches
        )
    }
    private func sourceAuditPermitted(_ generation: UUID) -> Bool {
        sourceAuditGeneration == generation && (sourceAuditMayUseNetwork || sourceAuditPriorityRequested)
    }
    private func publishSourceCheck(_ check: EpisodeSourceCheck, generation: UUID) {
        guard sourceAuditGeneration == generation else { return }
        // Real playback evidence wins over a concurrent metadata check.
        let currentStatus = episodeSourceChecks[check.ruleID]?.status
        guard currentStatus != .played else { return }
        if check.status == .checking, let currentStatus, Self.isTerminalAuditStatus(currentStatus) {
            return
        }
        episodeSourceChecks[check.ruleID] = check
        sourceQualityRevision &+= 1
    }

    func sourceCheck(for rule: OnlineSourceRule, episode: Episode) -> EpisodeSourceCheck {
        guard sourceAuditMatchesEpisode(episode.id) else { return .init(ruleID: rule.id, status: .untested) }
        return episodeSourceChecks[rule.id] ?? .init(ruleID: rule.id, status: .untested)
    }
    func resolveCheckedSource(_ check: EpisodeSourceCheck, selection: DirectSourceSelection) async throws -> PlaybackRoute {
        guard let candidate = check.candidate,
              let rule = onlineRules.first(where: { $0.id == check.ruleID }), sourceAuditMatchesEpisode(selection.episode.id) else {
            throw DirectServiceError("检测结果已过期，请重新检测本集。")
        }
        // Reissue signed media URLs on selection, using the exact checked episode and line.
        do {
            return try await resolveInlineSource(selection: selection, rule: rule, startAt: selection.startAt ?? 0,
                subject: candidate.subject, sourceEpisode: candidate.episode, confirmedEpisodes: check.episodes.isEmpty ? [candidate.episode] : check.episodes)
        } catch is CancellationError { throw CancellationError() }
        catch {
            if sourceAuditMatchesEpisode(selection.episode.id) {
                let prev = episodeSourceChecks[rule.id]
                episodeSourceChecks[rule.id] = .init(
                    ruleID: rule.id,
                    status: .failed,
                    reason: "切换时重新解析失败，请重试",
                    probe: prev?.probe ?? check.probe,
                    candidate: prev?.candidate ?? check.candidate,
                    episodes: prev?.episodes.isEmpty == false ? (prev?.episodes ?? []) : check.episodes,
                    matches: prev?.matches.isEmpty == false ? (prev?.matches ?? []) : check.matches
                )
                sourceQualityRevision &+= 1
            }
            throw error
        }
    }
}

#if DEBUG
public extension AppModel {
    func seedSourceAuditPreview(subject: Subject, episode: Episode) {
        guard usesFixtures, ProcessInfo.processInfo.arguments.contains("--demo-audit-states"), let original = onlineRules.first,
              let raw = try? JSONEncoder().encode(original), let object = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return }
        var rules: [OnlineSourceRule] = []
        for name in ["可用片源（自造）", "检测中片源（自造）", "失败片源（自造）"] {
            var copy = object
            var args = copy["arguments"] as? [String: Any] ?? [:]; args["name"] = name; copy["arguments"] = args
            if let data = try? JSONSerialization.data(withJSONObject: copy), let rule = try? JSONDecoder().decode(OnlineSourceRule.self, from: data) { rules.append(rule) }
        }
        guard rules.count == 3 else { return }
        onlineRules = rules
        sourceAuditKey = Self.sourceAuditKey(subjectID: subject.id, episodeID: episode.id, sort: episode.sort)
        sourceAuditRunning = true
        let readyWork = OnlineSourceSubject(
            id: "show", name: "星海邮差（自造）",
            url: URL(string: "https://source.example/show")!, sourceID: rules[0].id
        )
        let alternateWork = OnlineSourceSubject(
            id: "show-cht", name: "星海郵差 繁中版（自造）",
            url: URL(string: "https://source.example/show-cht")!, sourceID: rules[0].id
        )
        let readyEpisodes: [OnlineSourceEpisode] = [
            .init(id: "chs-1", number: 1, title: "第1话", channel: "简中", url: URL(string: "https://source.example/chs/1")!, channelID: "chs"),
            .init(id: "chs-5", number: 5, title: "第5话", channel: "简中", url: URL(string: "https://source.example/chs/5")!, channelID: "chs"),
            .init(id: "cht-1", number: 1, title: "第1话", channel: "繁中", url: URL(string: "https://source.example/cht/1")!, channelID: "cht"),
            .init(id: "cht-5", number: 5, title: "第5话", channel: "繁中", url: URL(string: "https://source.example/cht/5")!, channelID: "cht"),
        ]
        let definiteVerdict = SourceTitleVerdict(
            confidence: .definite, reasons: ["标题一致"], matchedName: readyWork.name,
            pageSeasons: [], ownSeasons: [], pagePart: nil, ownPart: nil
        )
        let probableVerdict = SourceTitleVerdict(
            confidence: .probable, reasons: ["含繁体版本标注"], matchedName: alternateWork.name,
            pageSeasons: [], ownSeasons: [], pagePart: nil, ownPart: nil
        )
        let readyMatches: [OnlinePlaybackMatch] = [
            .init(rule: rules[0], subject: readyWork, titleVerdict: definiteVerdict,
                  episodeMapping: .init(), episodes: readyEpisodes, searchKeyword: subject.title, pageAttempted: true),
            .init(rule: rules[0], subject: alternateWork, titleVerdict: probableVerdict,
                  episodeMapping: .init(), episodes: [], searchKeyword: subject.title, pageAttempted: false),
        ]
        episodeSourceChecks = [
            rules[0].id: .init(
                ruleID: rules[0].id, status: .ready,
                probe: .init(height: 1080, declaredBitrate: 2_400_000),
                candidate: .init(rule: rules[0], subject: readyWork, episode: readyEpisodes[1]),
                episodes: readyEpisodes, matches: readyMatches
            ),
            rules[1].id: .init(ruleID: rules[1].id, status: .checking),
            rules[2].id: .init(ruleID: rules[2].id, status: .failed, reason: "请求超时 · 可重试"),
        ]
        sourceQualityRevision &+= 1
    }
}
#endif
