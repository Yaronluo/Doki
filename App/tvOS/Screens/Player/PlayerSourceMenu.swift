import AVKit
import Observation
import DokiCore
import DokiAppCore

/// The native menu host owns material, geometry, focus and dismissal. This object
/// only supplies menu content and cancels asynchronous source work on teardown.
@MainActor @Observable
final class PlayerSourceMenu {
    @MainActor
    private final class MenuContext {
        let model: AppModel
        let subject: Subject
        let episode: Episode
        let currentSourceID: String
        let keepsMenuPresented: Bool
        let keepsMenuPresentedOnResolve: Bool
        let switchingTarget: (ruleID: String, sourceID: String?, sourceName: String)?
        let onManualSelection: () -> Void
        let isCurrentPlaybackActive: () -> Bool
        let onResolveStarted: ((OnlineSourceRule, OnlineSourceEpisode) -> Void)?
        let onResolveFailed: ((OnlineSourceRule, String) -> Void)?
        let onCancelSwitch: (() -> Void)?
        let onSelectLine: ((OnlineSourceRule, OnlineSourceSubject, OnlineSourceEpisode, [OnlineSourceEpisode], Bool) -> Void)?
        let onResolved: (PlaybackRoute) -> Void

        init(
            model: AppModel,
            subject: Subject,
            episode: Episode,
            currentSourceID: String,
            keepsMenuPresented: Bool,
            keepsMenuPresentedOnResolve: Bool,
            switchingTarget: (ruleID: String, sourceID: String?, sourceName: String)? = nil,
            onManualSelection: @escaping () -> Void,
            isCurrentPlaybackActive: @escaping () -> Bool,
            onResolveStarted: ((OnlineSourceRule, OnlineSourceEpisode) -> Void)? = nil,
            onResolveFailed: ((OnlineSourceRule, String) -> Void)? = nil,
            onCancelSwitch: (() -> Void)? = nil,
            onSelectLine: ((OnlineSourceRule, OnlineSourceSubject, OnlineSourceEpisode, [OnlineSourceEpisode], Bool) -> Void)? = nil,
            onResolved: @escaping (PlaybackRoute) -> Void
        ) {
            self.model = model
            self.subject = subject
            self.episode = episode
            self.currentSourceID = currentSourceID
            self.keepsMenuPresented = keepsMenuPresented
            self.keepsMenuPresentedOnResolve = keepsMenuPresentedOnResolve
            self.switchingTarget = switchingTarget
            self.onManualSelection = onManualSelection
            self.isCurrentPlaybackActive = isCurrentPlaybackActive
            self.onResolveStarted = onResolveStarted
            self.onResolveFailed = onResolveFailed
            self.onCancelSwitch = onCancelSwitch
            self.onSelectLine = onSelectLine
            self.onResolved = onResolved
        }

        var resolveAttributes: UIMenuElement.Attributes {
            keepsMenuPresentedOnResolve ? .keepsMenuPresented : []
        }

        func action(
            _ title: String,
            id: String,
            image: String? = nil,
            attributes: UIMenuElement.Attributes? = nil,
            state: UIMenuElement.State = .off,
            handler: @escaping @MainActor () -> Void
        ) -> UIAction {
            let effectiveAttributes = attributes ?? (keepsMenuPresented ? .keepsMenuPresented : [])
            return UIAction(
                title: title,
                image: image.flatMap(UIImage.init(systemName:)),
                identifier: .init("doki.source.\(id)"),
                attributes: effectiveAttributes,
                state: state
            ) { _ in
                self.onManualSelection()
                handler()
            }
        }
    }

    private(set) var revision = 0
    private(set) var statusRevision = 0
    private var rule: OnlineSourceRule?
    private var work: OnlineSourceSubject?
    private var showingDirectWork = false
    private var works: [OnlineSourceSubject] = []
    private var episodes: [OnlineSourceEpisode] = []
    private var busy = false
    private var message: String?
    private var continuePosition = true
    private var keyword: String?
    private var resolvingItem: OnlineSourceEpisode?
    private var resolvingRuleID: String?
    private var resolvesWithMenuPresented = true
    private var failedResolve: (ruleID: String, workURL: String, item: OnlineSourceEpisode)?
    @ObservationIgnored private var activeMenuContext: MenuContext?
    @ObservationIgnored private var keywordEditor: ((String, @escaping (String) -> Void) -> Void)?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var resolveTask: Task<Void, Never>?
    @ObservationIgnored private var resolveGeneration = UUID()

    var isResolving: Bool {
        _ = revision
        _ = statusRevision
        return resolvingItem != nil
    }

    var status: String? {
        _ = revision
        _ = statusRevision
        if let resolvingItem { return "正在解析线路：\(resolvingItem.title)…" }
        if busy { return "正在查询所选片源…" }
        if let message { return message + " · 可在换源菜单中重试" }
        if work != nil { return "请在换源菜单中确认线路和集数" }
        if rule != nil { return "请在换源菜单中确认作品" }
        return nil
    }

    func cancel() {
        cancelQueryTask(bumpRevision: false)
        cancelResolveTask(bumpRevision: true)
    }

    private func cancelQueryTask(bumpRevision: Bool) {
        generation = UUID()
        task?.cancel()
        task = nil
        if busy {
            busy = false
            message = "查询已取消，请重试"
            statusRevision += 1
            if bumpRevision { revision += 1 }
        }
    }

    private func cancelResolveTask(bumpRevision: Bool) {
        resolveGeneration = UUID()
        resolveTask?.cancel()
        resolveTask = nil
        let wasResolving = resolvingItem != nil
        let hadMenuPresented = resolvesWithMenuPresented
        resolvingItem = nil
        resolvingRuleID = nil
        resolvesWithMenuPresented = true
        if wasResolving {
            if hadMenuPresented {
                message = "解析已取消，请重试"
            }
            statusRevision += 1
            if bumpRevision { revision += 1 }
        }
    }

    func cancelResolveIfNeeded() {
        guard resolvingItem != nil, resolvesWithMenuPresented else { return }
        cancelResolveTask(bumpRevision: true)
    }

    func reset() {
        cancelQueryTask(bumpRevision: false)
        cancelResolveTask(bumpRevision: false)
        rule = nil; work = nil; showingDirectWork = false; works = []; episodes = []
        busy = false; message = nil; continuePosition = true; keyword = nil
        failedResolve = nil
        statusRevision += 1
        revision += 1
    }

    func menu(model: AppModel, subject: Subject, episode: Episode,
              currentSourceID: String,
              keepsMenuPresented: Bool = false,
              keepsMenuPresentedOnResolve: Bool = false,
              switchingTarget: (ruleID: String, sourceID: String?, sourceName: String)? = nil,
              onManualSelection: @escaping () -> Void = {},
              onRequestKeywordEdit: ((String, @escaping (String) -> Void) -> Void)? = nil,
              isCurrentPlaybackActive: @escaping () -> Bool = { false },
              onResolveStarted: ((OnlineSourceRule, OnlineSourceEpisode) -> Void)? = nil,
              onResolveFailed: ((OnlineSourceRule, String) -> Void)? = nil,
              onCancelSwitch: (() -> Void)? = nil,
              onSelectLine: ((OnlineSourceRule, OnlineSourceSubject, OnlineSourceEpisode, [OnlineSourceEpisode], Bool) -> Void)? = nil,
              onResolved: @escaping (PlaybackRoute) -> Void) -> UIMenu {
        keywordEditor = onRequestKeywordEdit
        let context = MenuContext(
            model: model,
            subject: subject,
            episode: episode,
            currentSourceID: currentSourceID,
            keepsMenuPresented: keepsMenuPresented,
            keepsMenuPresentedOnResolve: keepsMenuPresentedOnResolve,
            switchingTarget: switchingTarget,
            onManualSelection: onManualSelection,
            isCurrentPlaybackActive: isCurrentPlaybackActive,
            onResolveStarted: onResolveStarted,
            onResolveFailed: onResolveFailed,
            onCancelSwitch: onCancelSwitch,
            onSelectLine: onSelectLine,
            onResolved: onResolved
        )
        activeMenuContext = context
        // Read by the representable as part of its update signature.
        _ = revision

        var children: [UIMenuElement] = []
        if let switchingTarget, let onCancelSwitch {
            children.append(context.action(
                "取消切换到「\(switchingTarget.sourceName)」",
                id: "action.cancelSwitch",
                image: "xmark.circle",
                attributes: []
            ) {
                onCancelSwitch()
            })
        }
        let binding = model.sourceBindings[episode.id]
        let origin = model.activePlaybackRouteID.flatMap { model.directPlaybackOrigins[$0] }
        func effectiveStatus(_ value: OnlineSourceRule) -> EpisodeSourceStatus {
            model.effectiveSourceStatus(for: value, episode: episode)
        }
        let rules = model.onlineRules.sorted {
            let ls = effectiveStatus($0), rs = effectiveStatus($1)
            let lb = Self.menuBucket(for: ls), rb = Self.menuBucket(for: rs)
            if lb != rb { return lb < rb }
            if ls == .played, rs != .played { return true }
            if rs == .played, ls != .played { return false }
            let leftProbe = model.sourceCheck(for: $0, episode: episode).probe
            let rightProbe = model.sourceCheck(for: $1, episode: episode).probe
            if leftProbe?.height != rightProbe?.height { return (leftProbe?.height ?? 0) > (rightProbe?.height ?? 0) }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        if model.sourceAuditKey != nil {
            let audit = UIMenu(
                title: "本集检测",
                image: UIImage(systemName: "waveform.path.ecg"),
                identifier: .init("doki.source.menu.audit"),
                children: [
                    UIAction(title: model.sourceAuditProgress, identifier: .init("doki.source.audit.progress"), attributes: .disabled) { _ in },
                    context.action("重新检测本集", id: "audit.refresh", image: "arrow.clockwise") {
                        model.sourceAuditMayUseNetwork = true
                        model.startSourceAudit(subject: subject, episode: episode, force: true, prioritize: true)
                    },
                ]
            )
            audit.subtitle = model.sourceAuditProgress
            children.append(audit)
        }
        if self.rule == nil {
            if busy {
                children.append(UIAction(title: "正在准备所选片源…", identifier: .init("doki.source.action.busy"), attributes: .disabled) { _ in })
            }
            if let message {
                children.append(UIAction(title: message, identifier: .init("doki.source.action.message"), attributes: .disabled) { _ in })
            }
        }
        let items: [UIMenuElement] = rules.map { value in
            let check = model.sourceCheck(for: value, episode: episode)
            let outcome = model.sourceSearchOutcome(for: value.id, episodeID: episode.id)
            let status = effectiveStatus(value)
            let isCurrent: Bool
            if isCurrentPlaybackActive(), let origin {
                isCurrent = origin.rule.id == value.id
            } else {
                isCurrent = value.id == binding?.ruleID && binding?.episode.id == currentSourceID
            }
            let icon = status.group == 0 ? "checkmark.circle.fill" : status.group == 2 ? "xmark.circle.fill" : "clock"
            let summary = check.status == .untested ? (outcome?.summary ?? check.summary) : check.summary
            let tintColor: UIColor? = status.group == 0 ? .systemGreen : (status.group == 2 ? .systemRed : nil)
            let tintedImage = tintColor.flatMap { color in
                UIImage(systemName: icon)?.withTintColor(color, renderingMode: .alwaysOriginal)
            } ?? UIImage(systemName: icon)

            if !value.supported || !model.isOnlineRuleEnabled(value.id) {
                var attributes: UIMenuElement.Attributes = [.disabled]
                if status.group == 2 { attributes.insert(.destructive) }
                let entry = UIAction(
                    title: value.name,
                    image: tintedImage,
                    identifier: .init("doki.source.rule.\(value.id)"),
                    attributes: attributes,
                    state: isCurrent ? .on : .off
                ) { _ in }
                entry.subtitle = !value.supported ? "规则暂不支持" : "已停用"
                return entry
            }

            let ruleChildren: [UIMenuElement]
            if self.rule?.id == value.id {
                ruleChildren = ruleSubmenuChildren(for: value, context: context)
            } else {
                ruleChildren = [
                    UIDeferredMenuElement.uncached { [weak self] completion in
                        MainActor.assumeIsolated {
                            guard let self else {
                                completion([])
                                return
                            }
                            completion(self.expandRule(value))
                        }
                    }
                ]
            }
            let ruleOptions: UIMenu.Options = status.group == 2 ? .destructive : []
            let ruleMenu = UIMenu(
                title: value.name,
                image: tintedImage,
                identifier: .init("doki.source.rule.\(value.id)"),
                options: ruleOptions,
                children: ruleChildren
            )
            let isSwitchingRule = switchingTarget?.ruleID == value.id
                || (resolvingItem != nil && resolvingRuleID == value.id)
            if isCurrent {
                ruleMenu.subtitle = "正在播放"
            } else if isSwitchingRule {
                ruleMenu.subtitle = "正在切换…"
            } else {
                let adRisk = MediaHostReputation.isAdHeavyOrDemoted(
                    check.probe?.mediaHost, demoted: model.sourceSelectionPreferences.demotedMediaHosts
                )
                ruleMenu.subtitle = adRisk ? summary + " · 含广告风险" : summary
            }
            return ruleMenu
        }
        // Always surface detected-available lines first, and keep live checking,
        // pending confirmation/retry, untested, and unavailable separated.
        let untestedTitle = model.sourceAuditRunning ? "等待检测" : "尚未检测"
        for (bucket, idSuffix, title) in [
            (0, "0", "本集可用"),
            (1, "checking", "检测中"),
            (2, "confirm", "待确认或可重试"),
            (3, "untested", untestedTitle),
            (4, "2", "本集不可用 · 可手动重试"),
        ] {
            let members = zip(rules, items).filter { Self.menuBucket(for: effectiveStatus($0.0)) == bucket }.map(\.1)
            if !members.isEmpty {
                children.append(UIMenu(
                    title: "\(title)（\(members.count)）",
                    identifier: .init("doki.source.group.\(idSuffix)"),
                    options: .displayInline,
                    children: members
                ))
            }
        }
        if model.sourceAuditKey == nil, !model.usesFixtures, !items.isEmpty {
            children.append(context.action("检测本集可用线路", id: "audit.refresh", image: "waveform.path.ecg") {
                model.sourceAuditMayUseNetwork = true
                model.startSourceAudit(subject: subject, episode: episode, force: true, prioritize: true)
            })
        }
        if items.isEmpty {
            children.append(context.action("载入片源", id: "action.reloadRules", image: "arrow.clockwise") { [weak self] in
                guard let self else { return }
                cancelQueryTask(bumpRevision: false)
                let token = generation
                task = Task { @MainActor in
                    await model.loadOnlineRules()
                    guard !Task.isCancelled, generation == token else { return }
                    statusRevision += 1
                    revision += 1
                }
            })
        }
        return UIMenu(
            title: "换源",
            image: UIImage(systemName: "antenna.radiowaves.left.and.right"),
            identifier: .init("doki.player.source"),
            children: children
        )
    }

    @discardableResult
    func openRuleForTesting(
        _ rule: OnlineSourceRule,
        model: AppModel,
        subject: Subject,
        episode: Episode,
        currentSourceID: String,
        keepsMenuPresented: Bool = true,
        keepsMenuPresentedOnResolve: Bool = true,
        switchingTarget: (ruleID: String, sourceID: String?, sourceName: String)? = nil,
        isCurrentPlaybackActive: @escaping () -> Bool = { false },
        onResolveStarted: ((OnlineSourceRule, OnlineSourceEpisode) -> Void)? = nil,
        onResolveFailed: ((OnlineSourceRule, String) -> Void)? = nil,
        onCancelSwitch: (() -> Void)? = nil,
        onSelectLine: ((OnlineSourceRule, OnlineSourceSubject, OnlineSourceEpisode, [OnlineSourceEpisode], Bool) -> Void)? = nil,
        onResolved: @escaping (PlaybackRoute) -> Void = { _ in }
    ) -> [UIMenuElement] {
        activeMenuContext = MenuContext(
            model: model,
            subject: subject,
            episode: episode,
            currentSourceID: currentSourceID,
            keepsMenuPresented: keepsMenuPresented,
            keepsMenuPresentedOnResolve: keepsMenuPresentedOnResolve,
            switchingTarget: switchingTarget,
            onManualSelection: {},
            isCurrentPlaybackActive: isCurrentPlaybackActive,
            onResolveStarted: onResolveStarted,
            onResolveFailed: onResolveFailed,
            onCancelSwitch: onCancelSwitch,
            onSelectLine: onSelectLine,
            onResolved: onResolved
        )
        return expandRule(rule)
    }

    private func expandRule(_ value: OnlineSourceRule) -> [UIMenuElement] {
        guard let context = activeMenuContext else { return [] }
        context.onManualSelection()
        open(
            rule: value,
            currentSourceID: context.currentSourceID,
            model: context.model,
            subject: context.subject,
            episode: context.episode,
            notifyRevision: false
        )
        return ruleSubmenuChildren(for: value, context: context)
    }

    private func expandWork(_ item: OnlineSourceSubject, in value: OnlineSourceRule) -> [UIMenuElement] {
        guard let context = activeMenuContext else { return [] }
        context.onManualSelection()
        openWork(
            rule: value,
            work: item,
            showingDirectWork: false,
            model: context.model,
            subject: context.subject,
            episode: context.episode,
            notifyRevision: false
        )
        return workEpisodeElements(for: value, work: item, context: context)
    }

    private func ruleSubmenuChildren(for rule: OnlineSourceRule, context: MenuContext) -> [UIMenuElement] {
        var children: [UIMenuElement] = []
        if showingDirectWork, let directWork = work {
            children.append(context.action("返回作品", id: "action.backToWorks", image: "chevron.left") { [weak self] in
                guard let self else { return }
                cancelQueryTask(bumpRevision: false)
                showingDirectWork = false
                self.work = nil
                episodes = []
                busy = false
                message = nil
                failedResolve = nil
                if works.isEmpty {
                    query(
                        rule: rule,
                        work: nil,
                        model: context.model,
                        subject: context.subject,
                        episode: context.episode,
                        showingDirectWork: false,
                        notifyRevisionOnStart: true
                    )
                } else {
                    statusRevision += 1
                    revision += 1
                }
            })
            children.append(contentsOf: workEpisodeElements(for: rule, work: directWork, context: context))
            if let keywords = keywordMenu(for: rule, context: context) {
                children.append(keywords)
            }
            return children
        }

        if busy && self.work == nil {
            children.append(UIAction(title: "正在查询…", identifier: .init("doki.source.action.busy"), attributes: .disabled) { _ in })
        } else {
            if let message, self.work == nil {
                children.append(UIAction(title: message, identifier: .init("doki.source.action.message"), attributes: .disabled) { _ in })
            }
            let retained = retainedMatches(for: rule, model: context.model, episode: context.episode)
            let workMenus: [UIMenu] = works.enumerated().map { index, item in
                let workChildren: [UIMenuElement]
                if self.work == item {
                    workChildren = workEpisodeElements(for: rule, work: item, context: context)
                } else {
                    workChildren = [
                        UIDeferredMenuElement.uncached { [weak self] completion in
                            MainActor.assumeIsolated {
                                guard let self else {
                                    completion([])
                                    return
                                }
                                completion(self.expandWork(item, in: rule))
                            }
                        }
                    ]
                }
                let entry = UIMenu(
                    title: item.name,
                    identifier: .init("doki.source.work.\(rule.id).\(index).\(item.id)"),
                    children: workChildren
                )
                if let match = retained.first(where: { $0.subject.id == item.id }) {
                    entry.subtitle = match.doubt
                }
                return entry
            }
            if !workMenus.isEmpty {
                children.append(UIMenu(
                    title: "选择作品",
                    identifier: .init("doki.source.menu.works"),
                    options: .displayInline,
                    children: workMenus
                ))
                children.append(context.action("搜索更多作品", id: "action.searchMore", image: "magnifyingglass") { [weak self] in
                    guard let self else { return }
                    query(
                        rule: rule,
                        work: nil,
                        model: context.model,
                        subject: context.subject,
                        episode: context.episode,
                        forceSearch: true,
                        showingDirectWork: false,
                        notifyRevisionOnStart: true
                    )
                })
            } else {
                children.append(context.action("搜索作品", id: "action.searchWorks", image: "magnifyingglass") { [weak self] in
                    self?.query(
                        rule: rule,
                        work: nil,
                        model: context.model,
                        subject: context.subject,
                        episode: context.episode,
                        showingDirectWork: false,
                        notifyRevisionOnStart: true
                    )
                })
                if message != nil {
                    children.append(context.action("重试", id: "action.retryWorks", image: "arrow.clockwise") { [weak self] in
                        self?.query(
                            rule: rule,
                            work: nil,
                            model: context.model,
                            subject: context.subject,
                            episode: context.episode,
                            forceSearch: true,
                            showingDirectWork: false,
                            notifyRevisionOnStart: true
                        )
                    })
                }
            }
        }
        if let keywords = keywordMenu(for: rule, context: context) {
            children.append(keywords)
        }
        return children
    }

    private func workEpisodeElements(
        for rule: OnlineSourceRule,
        work: OnlineSourceSubject,
        context: MenuContext
    ) -> [UIMenuElement] {
        var children: [UIMenuElement] = []
        if resolvingRuleID == rule.id, let resolvingItem {
            children.append(UIAction(title: "正在解析线路：\(resolvingItem.title)…", identifier: .init("doki.source.action.busy"), attributes: .disabled) { _ in })
            return children
        }
        if busy {
            children.append(UIAction(title: "正在查询…", identifier: .init("doki.source.action.busy"), attributes: .disabled) { _ in })
            return children
        }
        if let message {
            children.append(UIAction(title: message, identifier: .init("doki.source.action.message"), attributes: .disabled) { _ in })
            if let failed = failedResolve, failed.ruleID == rule.id, failed.workURL == work.url.absoluteString {
                children.append(context.action("重试", id: "action.retryResolve", image: "arrow.clockwise", attributes: context.resolveAttributes) { [weak self] in
                    self?.resolve(
                        rule: rule,
                        work: work,
                        item: failed.item,
                        model: context.model,
                        subject: context.subject,
                        episode: context.episode,
                        onResolved: context.onResolved
                    )
                })
            } else {
                children.append(context.action("重试", id: "action.retryEpisodes", image: "arrow.clockwise") { [weak self] in
                    self?.query(
                        rule: rule,
                        work: work,
                        model: context.model,
                        subject: context.subject,
                        episode: context.episode,
                        forceSearch: true,
                        showingDirectWork: self?.showingDirectWork ?? false,
                        notifyRevisionOnStart: true
                    )
                })
            }
        }
        if !context.currentSourceID.isEmpty {
            children.append(context.action("沿用当前进度", id: "action.continuePosition", state: continuePosition ? .on : .off) { [weak self] in
                guard let self else { return }
                continuePosition.toggle()
                statusRevision += 1
                revision += 1
            })
        }
        let channels = ManualEpisodeLayout.channels(episodes)
        let check = context.model.sourceCheck(for: rule, episode: context.episode)
        let status = context.model.effectiveSourceStatus(for: rule, episode: context.episode)
        let binding = context.model.sourceBindings[context.episode.id]
        func isPlaying(_ item: OnlineSourceEpisode) -> Bool {
            guard context.isCurrentPlaybackActive(), item.id == context.currentSourceID else { return false }
            if let origin = context.model.activePlaybackRouteID.flatMap({ context.model.directPlaybackOrigins[$0] }) {
                return origin.rule.id == rule.id && origin.episode == item && origin.candidate?.subject == work
            }
            return binding?.ruleID == rule.id && binding?.subject == work
        }
        func isSwitching(_ item: OnlineSourceEpisode) -> Bool {
            if let target = context.switchingTarget, target.ruleID == rule.id {
                return target.sourceID == nil || target.sourceID == item.id
            }
            return resolvingRuleID == rule.id && resolvingItem?.id == item.id
        }
        let currentLines = currentEpisodeCandidates(
            rule: rule,
            work: work,
            episodes: episodes,
            check: check,
            binding: binding,
            model: context.model,
            subject: context.subject,
            episode: context.episode
        )
        if !currentLines.isEmpty, (channels.count > 1 || status.group == 0 || binding?.ruleID == rule.id || check.candidate != nil) {
            let quickItems = currentLines.enumerated().map { index, item -> UIAction in
                let channelLabel = item.channel.trimmingCharacters(in: .whitespacesAndNewlines)
                let title = channelLabel.isEmpty ? "本集推荐 · \(item.title)" : "\(channelLabel) · \(item.title)"
                let isPlayingItem = isPlaying(item)
                let isSwitchingItem = !isPlayingItem && isSwitching(item)
                var entryAttributes: UIMenuElement.Attributes = context.resolveAttributes
                if isPlayingItem || isSwitchingItem { entryAttributes.insert(.disabled) }
                let entry = UIAction(
                    title: title,
                    identifier: .init("doki.source.quick.\(index).\(item.id)"),
                    attributes: entryAttributes,
                    state: isPlayingItem ? .on : .off
                ) { [weak self] _ in
                    guard !isPlaying(item), !isSwitching(item) else { return }
                    context.onManualSelection()
                    self?.activateLine(rule: rule, work: work, item: item, context: context)
                }
                if isPlayingItem {
                    entry.subtitle = "当前线路"
                } else if isSwitchingItem {
                    entry.subtitle = "正在切换至此线路…"
                } else if check.candidate?.episode.id == item.id, status.group == 0 {
                    entry.subtitle = check.summary
                } else if channels.count > 1 {
                    entry.subtitle = "切换至此线路"
                }
                return entry
            }
            children.append(UIMenu(
                title: "本集线路",
                identifier: .init("doki.source.menu.quick"),
                options: .displayInline,
                children: quickItems
            ))
        }
        for (channelIndex, channel) in channels.enumerated() {
            let items = channel.episodes.enumerated().map { episodeIndex, item in
                let isPlayingItem = isPlaying(item)
                let isSwitchingItem = !isPlayingItem && isSwitching(item)
                var entryAttributes: UIMenuElement.Attributes = context.resolveAttributes
                if isPlayingItem || isSwitchingItem { entryAttributes.insert(.disabled) }
                let action = UIAction(
                    title: item.title,
                    identifier: .init("doki.source.channel.\(channelIndex).\(episodeIndex).\(item.id)"),
                    attributes: entryAttributes,
                    state: isPlayingItem ? .on : .off
                ) { [weak self] _ in
                    guard !isPlaying(item), !isSwitching(item) else { return }
                    context.onManualSelection()
                    self?.activateLine(rule: rule, work: work, item: item, context: context)
                }
                if isSwitchingItem {
                    action.subtitle = "正在切换至此线路…"
                }
                return action
            }
            let channelTitle: String
            if channel.name.isEmpty {
                channelTitle = work.name
            } else if channels.count > 1 {
                channelTitle = "\(channel.name)（\(channel.episodes.count) 集）"
            } else {
                channelTitle = channel.name
            }
            children.append(UIMenu(
                title: channelTitle,
                identifier: .init("doki.source.menu.channel.\(channelIndex)"),
                options: .displayInline,
                children: items
            ))
        }
        return children
    }

    private func keywordMenu(for rule: OnlineSourceRule, context: MenuContext) -> UIMenu? {
        // Search-term editing is secondary to picking a retained work and
        // stays at the bottom of the native menu.
        let currentKeyword = keyword ?? context.subject.title
        let plan = SourceSearchPlan(context: context.model.sourceMatchContext(for: context.subject, episode: context.episode))
        var keywordActions: [UIMenuElement] = []
        for (index, suggestion) in plan.keywords(for: rule).prefix(4).enumerated() where suggestion != currentKeyword {
            keywordActions.append(context.action(suggestion, id: "keyword.\(index)") { [weak self] in
                guard let self else { return }
                keyword = suggestion
                showingDirectWork = false
                self.work = nil
                query(
                    rule: rule,
                    work: nil,
                    model: context.model,
                    subject: context.subject,
                    episode: context.episode,
                    showingDirectWork: false,
                    notifyRevisionOnStart: true
                )
            })
        }
        if let keywordEditor {
            keywordActions.append(UIAction(
                title: "自定义搜索词…",
                image: UIImage(systemName: "character.cursor.ibeam"),
                identifier: .init("doki.source.keyword.custom")
            ) { _ in
                keywordEditor(currentKeyword) { [weak self] text in
                    guard let self else { return }
                    keyword = text
                    showingDirectWork = false
                    self.work = nil
                    query(
                        rule: rule,
                        work: nil,
                        model: context.model,
                        subject: context.subject,
                        episode: context.episode,
                        forceSearch: true,
                        showingDirectWork: false,
                        notifyRevisionOnStart: true
                    )
                }
            })
        }
        guard !keywordActions.isEmpty else { return nil }
        return UIMenu(
            title: "搜索词：\(currentKeyword)",
            identifier: .init("doki.source.menu.keywords"),
            options: .displayInline,
            children: keywordActions
        )
    }

    private func retainedMatches(for rule: OnlineSourceRule, model: AppModel, episode: Episode) -> [OnlinePlaybackMatch] {
        let automatic = model.playbackMatchEpisodeID == episode.id
            ? model.playbackMatches.filter { $0.rule.id == rule.id } : []
        let checkMatches = model.sourceCheck(for: rule, episode: episode).matches
        if !checkMatches.isEmpty, automatic.isEmpty { return checkMatches }
        if checkMatches.isEmpty { return automatic }
        var combined = automatic
        for match in checkMatches {
            if let index = combined.firstIndex(where: { $0.subject == match.subject }) {
                if combined[index].episodes.isEmpty, !match.episodes.isEmpty {
                    combined[index] = match
                }
            } else {
                combined.append(match)
            }
        }
        return combined
    }

    private func currentEpisodeCandidates(
        rule: OnlineSourceRule,
        work: OnlineSourceSubject,
        episodes: [OnlineSourceEpisode],
        check: EpisodeSourceCheck,
        binding: DirectSourceBinding?,
        model: AppModel,
        subject: Subject,
        episode: Episode
    ) -> [OnlineSourceEpisode] {
        guard !episodes.isEmpty else { return [] }
        let context = model.sourceMatchContext(for: subject, episode: episode)
        let verdict = SourceTitleVerdict(
            confidence: .definite, reasons: [], matchedName: work.name,
            pageSeasons: [], ownSeasons: [], pagePart: nil, ownPart: nil
        )
        let mapping = SourceEpisodeMapper().map(episodes, context: context, verdict: verdict)
        var candidates = (!mapping.exact.isEmpty ? mapping.exact : mapping.probable).map(\.episode)
        if let checked = check.candidate, checked.subject == work,
           episodes.contains(checked.episode), !candidates.contains(checked.episode) {
            candidates.insert(checked.episode, at: 0)
        }
        if binding?.ruleID == rule.id, binding?.subject == work, let bound = binding?.episode,
           episodes.contains(bound), !candidates.contains(bound) {
            candidates.insert(bound, at: 0)
        }
        return candidates
    }

    private func open(
        rule: OnlineSourceRule,
        currentSourceID: String,
        model: AppModel,
        subject: Subject,
        episode: Episode,
        notifyRevision: Bool
    ) {
        if self.rule?.id != rule.id {
            keyword = nil
            works = []
            episodes = []
        }
        let binding = model.sourceBindings[episode.id]
        let origin = model.activePlaybackRouteID.flatMap { model.directPlaybackOrigins[$0] }
        let check = model.sourceCheck(for: rule, episode: episode)
        let status = model.effectiveSourceStatus(for: rule, episode: episode)
        let retained = retainedMatches(for: rule, model: model, episode: episode)
        let isCurrent = (origin?.rule.id == rule.id) || (binding?.ruleID == rule.id && binding?.episode.id == currentSourceID)
        let targetWork: OnlineSourceSubject?
        if origin?.rule.id == rule.id, let originWork = origin?.candidate?.subject {
            targetWork = originWork
        } else if isCurrent, let bound = binding?.subject {
            targetWork = bound
        } else if status.group == 0, let checked = check.candidate?.subject {
            targetWork = checked
        } else {
            targetWork = nil
        }
        guard let targetWork else {
            query(
                rule: rule,
                work: nil,
                model: model,
                subject: subject,
                episode: episode,
                showingDirectWork: false,
                notifyRevisionOnStart: notifyRevision
            )
            return
        }
        var knownWorks = retained.map(\.subject)
        if !knownWorks.contains(targetWork) {
            knownWorks.insert(targetWork, at: 0)
        }
        works = knownWorks
        openWork(
            rule: rule,
            work: targetWork,
            showingDirectWork: true,
            model: model,
            subject: subject,
            episode: episode,
            notifyRevision: notifyRevision
        )
    }

    private func openWork(
        rule: OnlineSourceRule,
        work: OnlineSourceSubject,
        showingDirectWork: Bool,
        model: AppModel,
        subject: Subject,
        episode: Episode,
        notifyRevision: Bool
    ) {
        let check = model.sourceCheck(for: rule, episode: episode)
        let retained = retainedMatches(for: rule, model: model, episode: episode)
        let cachedEpisodes: [OnlineSourceEpisode]
        if check.candidate?.subject == work, !check.episodes.isEmpty {
            cachedEpisodes = check.episodes
        } else if let match = retained.first(where: { $0.subject == work }), !match.episodes.isEmpty {
            cachedEpisodes = match.episodes
        } else {
            cachedEpisodes = []
        }
        guard !cachedEpisodes.isEmpty else {
            query(
                rule: rule,
                work: work,
                model: model,
                subject: subject,
                episode: episode,
                showingDirectWork: showingDirectWork,
                notifyRevisionOnStart: notifyRevision
            )
            return
        }
        cancelQueryTask(bumpRevision: false)
        self.rule = rule
        self.work = work
        self.showingDirectWork = showingDirectWork
        self.episodes = cachedEpisodes
        failedResolve = nil
        busy = false
        message = nil
        statusRevision += 1
        if notifyRevision { revision += 1 }
    }

    private func query(
        rule: OnlineSourceRule,
        work: OnlineSourceSubject?,
        model: AppModel,
        subject: Subject,
        episode: Episode,
        forceSearch: Bool = false,
        showingDirectWork: Bool = false,
        notifyRevisionOnStart: Bool = true
    ) {
        cancelQueryTask(bumpRevision: false)
        let token = generation
        self.rule = rule
        self.work = work
        self.showingDirectWork = showingDirectWork
        episodes = []
        failedResolve = nil

        if work == nil, !forceSearch, keyword == nil {
            let retained = retainedMatches(for: rule, model: model, episode: episode)
            if !retained.isEmpty {
                let retainedMatcher = SourceTitleMatcher(context: model.sourceMatchContext(for: subject, episode: episode))
                if let definite = retained.map(\.subject).first(where: {
                    retainedMatcher.identify($0.name, aliases: $0.aliases ?? []).confidence == .definite
                }), let hit = retained.first(where: { $0.subject.id == definite.id })?.searchKeyword {
                    model.rememberSourceKeyword(hit, ruleID: rule.id, subjectID: subject.id)
                }
                works = retained.map(\.subject)
                message = "已保留自动查找的 \(retained.count) 个作品；可选择或搜索更多"
                busy = false
                statusRevision += 1
                if notifyRevisionOnStart { revision += 1 }
                return
            }
        }

        busy = true
        message = nil
        statusRevision += 1
        if notifyRevisionOnStart { revision += 1 }

        task = Task { @MainActor in
            do {
                try Task.checkCancellation()
                if let work {
                    let found = try await model.onlineSource.episodes(work, rule: rule)
                    try Task.checkCancellation()
                    guard generation == token else { return }
                    model.recordSourceStage(rule.id, stage: .episodes, success: !found.isEmpty)
                    episodes = found
                    if found.isEmpty { message = "页面未提取到资源，可能需要更新规则" }
                } else {
                    let retained = retainedMatches(for: rule, model: model, episode: episode)
                    if subject.isRealCatalog, (model.catalogSubjects[subject.id]?.aliases ?? subject.aliases ?? []).isEmpty {
                        await model.refreshSubjectMetadata(subject.id)
                    }
                    try Task.checkCancellation()
                    guard generation == token else { return }
                    await model.ensureSourceSeriesHints(for: subject)
                    try Task.checkCancellation()
                    guard generation == token else { return }
                    let context = model.sourceMatchContext(for: subject, episode: episode)
                    let preferred = model.sourceKeywordHint(ruleID: rule.id, subjectID: subject.id)
                    var terms = SourceSearchPlan(context: context).keywords(for: rule, preferred: preferred)
                    if let keyword, !keyword.isEmpty {
                        // A typed/picked alias can carry brackets the site does
                        // not index; search its derived forms before the literal.
                        let forms = SourceSearchPlan.derivedForms(for: keyword, config: rule.arguments.searchConfig)
                        terms = forms + terms.filter { form in !forms.contains(form) }
                    }
                    let matcher = SourceTitleMatcher(context: context)
                    func verdict(_ item: OnlineSourceSubject) -> SourceTitleVerdict {
                        matcher.identify(item.name, aliases: item.aliases ?? [])
                    }
                    var found: [OnlineSourceSubject] = []
                    var seen = Set<String>()
                    var termForURL: [String: String] = [:]
                    for existing in retained.map(\.subject) where seen.insert(existing.url.absoluteString).inserted {
                        found.append(existing)
                    }
                    var errors: [String] = []
                    var successes = 0
                    let deadline = Date().addingTimeInterval(45)
                    var budgetEnded = false
                    for (index, term) in terms.prefix(12).enumerated() {
                        if Date() >= deadline { budgetEnded = true; break }
                        try Task.checkCancellation()
                        do {
                            let results = try await model.onlineSource.search(term, rule: rule, forceRefresh: forceSearch)
                            successes += 1
                            for item in results where seen.insert(item.url.absoluteString).inserted {
                                found.append(item)
                                termForURL[item.url.absoluteString] = term
                            }
                        } catch is CancellationError { throw CancellationError() }
                        catch { errors.append(error.localizedDescription) }
                        if found.contains(where: { verdict($0).confidence == .definite }),
                           (!forceSearch || index >= 2) {
                            break
                        }
                    }
                    try Task.checkCancellation()
                    guard generation == token else { return }
                    model.recordSourceStage(rule.id, stage: .search, success: successes > 0)
                    works = found.sorted {
                        let left = verdict($0).confidence, right = verdict($1).confidence
                        if left != right { return rank(left) < rank(right) }
                        return $0.name.count < $1.name.count
                    }
                    if let definite = works.first(where: { verdict($0).confidence == .definite }),
                       let hit = termForURL[definite.url.absoluteString] {
                        model.rememberSourceKeyword(hit, ruleID: rule.id, subjectID: subject.id)
                    }
                    if works.isEmpty {
                        message = budgetEnded ? "搜索预算已结束，部分别名尚未尝试；可修改搜索词继续" : (errors.first.map { EpisodeSourceStatus.searchFailed.userMessage(detail: $0) } ?? "已尝试的名称未搜到作品；可修改搜索词")
                    } else if !errors.isEmpty {
                        message = "部分搜索词失败，已保留 \(works.count) 个结果"
                    }
                }
            } catch is CancellationError { return }
            catch {
                guard generation == token else { return }
                guard !Task.isCancelled else { return }
                model.recordSourceStage(rule.id, stage: work == nil ? .search : .episodes, success: false)
                let detail = (error as? any LocalizedError)?.errorDescription ?? ""
                message = EpisodeSourceStatus.searchFailed.userMessage(detail: detail)
            }
            busy = false
            statusRevision += 1
            revision += 1
        }
    }

    private static func menuBucket(for status: EpisodeSourceStatus) -> Int {
        if status.group == 0 { return 0 }
        if status == .checking { return 1 }
        if status == .untested { return 3 }
        if status.group == 1 { return 2 }
        return 4
    }

    private func rank(_ confidence: SourceMatchConfidence) -> Int {
        switch confidence {
        case .definite: 0
        case .probable: 1
        case .conflict: 2
        }
    }

    private func activateLine(
        rule: OnlineSourceRule,
        work: OnlineSourceSubject,
        item: OnlineSourceEpisode,
        context: MenuContext
    ) {
        if let onSelectLine = context.onSelectLine {
            let confirmed = episodes.isEmpty ? [item] : episodes
            onSelectLine(rule, work, item, confirmed, continuePosition)
            return
        }
        resolve(
            rule: rule,
            work: work,
            item: item,
            model: context.model,
            subject: context.subject,
            episode: context.episode,
            onResolved: context.onResolved
        )
    }

    private func resolve(rule: OnlineSourceRule, work: OnlineSourceSubject, item: OnlineSourceEpisode,
                         model: AppModel, subject: Subject, episode: Episode,
                         onResolved: @escaping (PlaybackRoute) -> Void) {
        cancelResolveTask(bumpRevision: false)
        let token = resolveGeneration
        let keepMenuPresented = activeMenuContext?.keepsMenuPresentedOnResolve ?? true
        let resolveStartedHandler = activeMenuContext?.onResolveStarted
        let resolveFailedHandler = activeMenuContext?.onResolveFailed
        resolvesWithMenuPresented = keepMenuPresented
        resolvingItem = item
        resolvingRuleID = rule.id
        failedResolve = nil
        message = nil; statusRevision += 1; revision += 1
        resolveStartedHandler?(rule, item)
        let confirmed = episodes
        if !keepMenuPresented {
            self.rule = nil
            self.work = nil
            showingDirectWork = false
            works = []
            episodes = []
        }
        let isSwitch = activeMenuContext?.currentSourceID.isEmpty == false
        let context = model.sourceMatchContext(for: subject, episode: episode)
        let verdict = SourceTitleMatcher(context: context).identify(work.name, aliases: work.aliases ?? [])
        let matchesEpisode = SourceEpisodeMapper().map(confirmed, context: context, verdict: verdict)
            .exact.contains { $0.episode == item }
        let switchStart: SourceSwitchStart
        if !continuePosition {
            switchStart = .restart
        } else {
            switchStart = matchesEpisode ? .resume : .confirmRestart
        }
        let resume = isSwitch ? 0 : (model.sourceSelection?.startAt ?? model.savedResumeSeconds(for: episode))
        resolveTask = Task { @MainActor in
            do {
                try Task.checkCancellation()
                let selection = DirectSourceSelection(subject: subject, episode: episode, startAt: resume, autoStart: false)
                var route = try await model.resolveInlineSource(selection: selection, rule: rule, startAt: resume,
                    subject: work, sourceEpisode: item, confirmedEpisodes: confirmed, deferSelection: isSwitch)
                try Task.checkCancellation()
                guard resolveGeneration == token else { return }
                if isSwitch {
                    route.sourceSwitchStart = switchStart
                }
                if self.rule?.id == rule.id {
                    self.rule = nil; self.work = nil; showingDirectWork = false; works = []; episodes = []
                }
                continuePosition = true
                resolveTask = nil
                resolvingItem = nil; resolvingRuleID = nil; resolvesWithMenuPresented = true; failedResolve = nil
                statusRevision += 1; revision += 1
                onResolved(route)
            } catch is CancellationError {
                guard resolveGeneration == token else { return }
                resolveTask = nil
                resolvingItem = nil
                resolvingRuleID = nil
                resolvesWithMenuPresented = true
                statusRevision += 1
                revision += 1
            }
            catch {
                guard resolveGeneration == token else { return }
                let detail = (error as? any LocalizedError)?.errorDescription ?? ""
                let errorMessage = EpisodeSourceStatus.mediaFailed.userMessage(detail: detail)
                resolveTask = nil
                resolvingItem = nil
                resolvingRuleID = nil
                resolvesWithMenuPresented = true
                if keepMenuPresented {
                    failedResolve = (rule.id, work.url.absoluteString, item)
                    message = errorMessage
                } else {
                    failedResolve = nil
                    message = nil
                }
                statusRevision += 1; revision += 1
                resolveFailedHandler?(rule, errorMessage)
            }
        }
    }
}
