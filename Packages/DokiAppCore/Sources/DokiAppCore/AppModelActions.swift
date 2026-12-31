import Foundation
import DokiCore

@MainActor
public extension AppModel {
    /// The library list for the selected category. Local fixtures and the real
    /// Bangumi catalog use the same state rules; "今日放送" comes from the
    /// calendar snapshot instead of the weekday field so it matches the counts.
    func filteredSubjects(for filter: LibraryFilter? = nil) -> [Subject] {
        let all = usesFixtures ? library.subjects : allFollowedSubjects
        switch filter ?? libraryFilter {
        case .all:
            return all
        case .watching:
            return all.filter { $0.followState == .watching }
        case .today:
            let ids = todayFollowedSubjectIDs
            return all.filter { ids.contains($0.id) }
        case .planned:
            return all.filter { $0.followState == .planned }
        case .completed:
            return all.filter { $0.followState == .completed }
        case .paused:
            return all.filter { $0.followState == .paused }
        case .dropped:
            return all.filter { $0.followState == .dropped }
        }
    }

    var todayFollowedSubjectIDs: Set<String> {
        if usesFixtures { return Set(library.todayEntries.map(\.subject.id)) }
        return Set(todayCatalog.map(\.id))
    }

    var libraryCounts: [LibraryFilter: Int] {
        _ = usesFixtures
        _ = library.subjects.isEmpty
        _ = catalogDays.isEmpty
        _ = catalogSubjects.isEmpty
        _ = catalogEpisodes.isEmpty
        _ = calendarAirings.isEmpty
        _ = calendarBgmlistEndDates.isEmpty
        _ = calendarCompletionRevision
        _ = followOverrides.isEmpty
        _ = accountCollectionIDs.isEmpty
        let version = derivedStateVersion
        let weekday = Calendar.current.component(.weekday, from: .now)
        if let cached = cachedLibraryCounts,
           cached.version == version,
           cached.weekday == weekday {
            return cached.value
        }
        let all = usesFixtures ? library.subjects : allFollowedSubjects
        let today = todayFollowedSubjectIDs
        var watching = 0
        var todayCount = 0
        var planned = 0
        var completed = 0
        var paused = 0
        var dropped = 0
        for subject in all {
            if today.contains(subject.id) { todayCount += 1 }
            switch subject.followState {
            case .watching: watching += 1
            case .planned: planned += 1
            case .completed: completed += 1
            case .paused: paused += 1
            case .dropped: dropped += 1
            }
        }
        let counts: [LibraryFilter: Int] = [
            .all: all.count,
            .watching: watching,
            .today: todayCount,
            .planned: planned,
            .completed: completed,
            .paused: paused,
            .dropped: dropped,
        ]
        cachedLibraryCounts = (version, weekday, counts)
        return counts
    }

    func dayEntries(for date: Date) -> [AiringEntry] {
        library.airingEntries(on: date)
    }

    // MARK: Actions

    /// Records a local follow/watch edit so 「最近活动」 reorders immediately.
    func markFollowActivity(_ subjectID: String, at date: Date = .now) {
        if let existing = followChangedAt[subjectID], existing >= date { return }
        followChangedAt[subjectID] = date
    }

    /// Manual `markWatched` toggles one episode override; mirror that into
    /// `followChangedAt` and `manualWatchChangedAt` while ignoring multi-key
    /// restores and key removals (sync reconciliation clears overrides, which
    /// is not user activity).
    func noteManualWatchOverrideActivity(from previous: [String: Bool]) {
        var changedEpisodeID: String?
        for (episodeID, watched) in manualWatchOverrides where previous[episodeID] != watched {
            guard changedEpisodeID == nil else { return }
            changedEpisodeID = episodeID
        }
        guard let episodeID = changedEpisodeID else { return }
        manualWatchChangedAt[episodeID] = .now
        guard let subjectID = episode(id: episodeID)?.subjectID else { return }
        markFollowActivity(subjectID)
    }

    func setFollowState(_ subject: Subject, state: Subject.FollowState) {
        let now = Date.now
        let previousState = subject.isRealCatalog
            ? resolvedFollowState(for: subject.id)
            : (followOverrides[subject.id] ?? subject.followState)
        followOverrides[subject.id] = state
        if previousState != state || collectionStateChangedAt[subject.id] == nil {
            collectionStateChangedAt[subject.id] = now
        }
        markFollowActivity(subject.id, at: now)
        if subject.isRealCatalog {
            catalogSubjects[subject.id]?.followState = state
            persistCatalog()
            recordSyncedCollectionState(for: subject, state: state)
        } else if let index = library.subjects.firstIndex(where: { $0.id == subject.id }) {
            library.subjects[index].followState = state
        }
        let queuedBangumi = enqueueCollection(subject, state: state)
        let suffix: String
        if queuedBangumi {
            suffix = "（待同步）"
        } else if progressSyncConfig.isEnabled && progressSyncConfig.isConfigured && progressSyncUserKey != nil && subject.isRealCatalog {
            suffix = "（云端同步）"
        } else {
            suffix = "（本机）"
        }
        showToast("已设为" + state.title + suffix)
    }

    /// Reminder state is device-local and independent from the Bangumi
    /// collection. A watching show defaults to reminders on; everything else
    /// defaults to off until the user explicitly enables it.
    func isAiringReminderEnabled(for subject: Subject) -> Bool {
        guard airingRemindersAuthorized else { return false }
        if let override = reminderOverrides[subject.id] { return override }
        return resolvedFollowState(for: subject.id) == .watching
    }

    func setAiringReminder(_ enabled: Bool, for subject: Subject) {
        reminderOverrides[subject.id] = enabled
    }

    /// Device-local override used by the settings summary to clear reminders
    /// without resolving every subject.
    func setAiringReminder(_ enabled: Bool, forSubjectID id: String) {
        reminderOverrides[id] = enabled
    }

    /// All subjects with an active device-local reminder (explicit overrides plus
    /// default-enabled watching shows that have not been muted).
    var activeAiringReminderSubjects: [Subject] {
        var seen = Set<String>()
        var result: [Subject] = []
        for subject in allFollowedSubjects where seen.insert(subject.id).inserted {
            if let override = reminderOverrides[subject.id] {
                if override { result.append(subject) }
            } else if resolvedFollowState(for: subject.id) == .watching {
                result.append(subject)
            }
        }
        for (subjectID, enabled) in reminderOverrides where enabled && seen.insert(subjectID).inserted {
            if let subject = subject(id: subjectID) ?? catalogSubjects[subjectID] {
                result.append(subject)
            }
        }
        return result
    }

    var activeAiringReminderCount: Int {
        activeAiringReminderSubjects.count
    }

    func disableAllAiringReminders() {
        var next = reminderOverrides
        for key in Array(next.keys) where next[key] == true {
            next[key] = false
        }
        for subject in allFollowedSubjects where resolvedFollowState(for: subject.id) == .watching {
            next[subject.id] = false
        }
        reminderOverrides = next
    }

    func toggleFollow(_ subject: Subject) {
        if subject.isRealCatalog {
            // Account imports set catalogSubjects.followState without an override;
            // deriving only from followOverrides made those shows impossible to pause.
            let current = followOverrides[subject.id] ?? subject.followState
            let next: Subject.FollowState = current == .watching ? .paused : .watching
            followOverrides[subject.id] = next
            catalogSubjects[subject.id]?.followState = next
            markFollowActivity(subject.id)
            persistCatalog()
            recordSyncedCollectionState(for: subject, state: next)
            enqueueCollection(subject, state: next)
            showToast(next == .watching ? "已加入追番" : "已暂停追番")
            return
        }
        guard let index = library.subjects.firstIndex(where: { $0.id == subject.id }) else { return }
        let current = library.subjects[index].followState
        let next: Subject.FollowState
        switch current {
        case .watching: next = .paused
        case .paused, .dropped: next = .watching
        case .planned: next = .watching
        case .completed: next = .watching
        }
        library.subjects[index].followState = next
        followOverrides[subject.id] = next
        markFollowActivity(subject.id)
        showToast(next == .watching ? "已加入追看" : "已更新追番状态（本地演示）")
    }

    func refreshDemoContent() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        try? await Task.sleep(for: .milliseconds(650))
        lastRefresh = .now
        isRefreshing = false
    }

    func checkHubConnection() async {
        let trimmed = hubURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            hubState = .notConfigured
            return
        }
        guard let url = configuredHubURL else {
            hubState = .failed("请填写不含路径、凭据或查询参数的完整 http(s) Hub 根地址。")
            return
        }

        hubState = .checking
        do {
            let version = try await HubHealthClient.check(baseURL: url)
            guard hubURLString.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }
            hubState = .connected(version)
            showToast("Hub 可达")
        } catch {
            guard hubURLString.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }
            let message = (error as? any LocalizedError)?.errorDescription ?? "无法连接 Hub。"
            hubState = .failed(String(message.prefix(140)))
        }
    }

    func selectSource(_ source: SourceProvider) {
        guard source.status != .disabled else { return }
        enabledSourceIDs.insert(source.id)
        selectedSourceID = source.id
        showToast("已选择 \(source.name)（演示源，未发起真实解析）")
    }

    func toggleSource(_ source: SourceProvider) {
        guard source.status != .disabled else {
            showToast("该规则格式不兼容，已禁用")
            return
        }
        if enabledSourceIDs.contains(source.id) {
            enabledSourceIDs.remove(source.id)
            if selectedSourceID == source.id {
                selectedSourceID = enabledSources.first?.id ?? ""
            }
        } else {
            enabledSourceIDs.insert(source.id)
            if selectedSource == nil { selectedSourceID = source.id }
        }
    }
}
