import AVKit
import DokiCore
import DokiDanmaku
import DokiAppCore

/// Supplies shared actions and check states for the compact system player menu.
/// Common playback toggles stay shallow; matching stays its own section.
@MainActor
struct PlayerDanmakuMenu {
    let model: AppModel
    let episode: Episode?
    let offsetSeconds: Double
    let setOffset: (Double) -> Void
    let onRefresh: () -> Void
    let onSearchCandidates: () -> Void
    let onChanged: () -> Void
    var videoDuration: Double? = nil
    var onKeywordSearch: (() -> Void)? = nil
    var onAddBlockedKeyword: (() -> Void)? = nil
    var onCustomOffset: (() -> Void)? = nil
    /// iOS `UIButton.menu` keeps its popup open for live tweaks; tvOS transport-bar
    /// menus prefer the system dismissal-on-select behavior unless opted in.
    var keepsMenuPresented: Bool = true

    private var preferences: DanmakuPreferences { model.danmakuPreferences }

    /// Short current-value badge for the transport-bar menu title.
    var shortStatusTitle: String {
        guard let episode else { return preferences.enabled ? "开" : "关" }
        return model.isPlayerDanmakuEnabled(for: episode) ? "开" : "关"
    }

    func make(title: String = "弹幕") -> UIMenu {
        var children: [UIMenuElement] = [statusAction]
        if currentError != nil {
            children.append(action("重新加载弹幕", image: "arrow.clockwise", keepsPresented: true, identifier: "top.refresh") { onRefresh() })
        }
        // Align with settings first page: enable / preset / size / opacity / density / area.
        children.append(UIMenu(title: "常用", identifier: .init("doki.danmaku.常用"), options: .displayInline, children: [
            enabledAction, presetMenu, fontScaleMenu, opacityMenu, densityMenu, areaMenu,
        ]))
        children.append(moreDisplayMenu)
        children.append(UIMenu(title: "时间轴", identifier: .init("doki.danmaku.时间轴"), options: .displayInline, children: [offsetMenu]))
        if let episode { children.append(sourceMenu(episode: episode)) }
        if !keepsMenuPresented, let episode, let shifts = perSourceShiftMenu(episode: episode) {
            children.append(shifts)
        }
        children.append(UIMenu(title: "文字", identifier: .init("doki.danmaku.文字"), options: .displayInline, children: [textConversionMenu]))
        if !matchingChildren.isEmpty {
            children.append(UIMenu(title: "匹配", identifier: .init("doki.danmaku.匹配"), options: .displayInline, children: matchingChildren))
        }
        if let onAddBlockedKeyword {
            let blockAction = action(
                "添加屏蔽词…",
                subtitle: "当前 \(preferences.blockedKeywords.count) 个关键词",
                image: "eye.slash",
                keepsPresented: false,
                identifier: "extra.block"
            ) { onAddBlockedKeyword() }
            children.append(UIMenu(title: "屏蔽", identifier: .init("doki.danmaku.屏蔽"), options: .displayInline, children: [blockAction]))
        }
        return UIMenu(title: title, image: UIImage(systemName: "text.bubble"),
                      identifier: .init("doki.player.danmaku"), children: children)
    }

    private var durationWarning: String? {
        guard let episode else { return nil }
        return model.danmakuDurationWarning(for: episode, videoDuration: videoDuration)
    }

    /// The concrete reason (HTTP 302, quota, blocked address…) belongs on the
    /// first row: a menu that only says "弹幕暂不可用" leaves the user with no
    /// way to tell a transient network failure from a wrong match.
    private var currentError: String? {
        guard let episode, let error = model.danmakuErrors[episode.id],
              !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return error
    }

    private var statusAction: UIAction {
        let item = UIAction(title: status, attributes: .disabled) { _ in }
        item.subtitle = currentError ?? durationWarning
        return item
    }

    private var status: String {
        guard let episode else { return "没有当前章节" }
        if !preferences.enabled { return "弹幕已关闭" }
        if !model.isPlayerDanmakuEnabled(for: episode) {
            return "本集弹幕来源已关闭"
        }
        let error = model.danmakuErrors[episode.id]
        if model.isDanmakuLoading(episode) {
            if let timeline = model.timeline(for: episode) {
                return "弹幕已加载 · \(timeline.items.count) 条 · 正在刷新"
            }
            return "正在读取弹幕"
        }
        guard model.isDanmakuMapped(episode) else {
            if error?.isEmpty == false { return "弹幕暂不可用" }
            if !model.danmakuCandidates(for: episode).isEmpty { return "弹幕待确认" }
            return "弹幕待匹配"
        }
        if let timeline = model.timeline(for: episode) {
            if error?.isEmpty == false { return "弹幕已加载 · \(timeline.items.count) 条 · 刷新失败" }
            return "弹幕已加载 · \(timeline.items.count) 条"
        }
        return error?.isEmpty == false ? "弹幕暂不可用" : "正在读取弹幕"
    }

    private var enabledAction: UIAction {
        let enabled = model.isPlayerDanmakuEnabled(for: episode)
        return action(
            "启用弹幕",
            subtitle: enabled ? "已开启" : "已关闭",
            state: enabled ? .on : .off,
            keepsPresented: true
        ) {
            model.setPlayerDanmakuEnabled(!model.isPlayerDanmakuEnabled(for: episode), for: episode)
        }
    }

    private var presetMenu: UIMenu {
        let current = preferences.matchingPreset
        let items = DanmakuPreferences.Preset.allCases.map { preset in
            action(
                preset.title,
                subtitle: preset.summary,
                state: current == preset ? .on : .off,
                keepsPresented: true,
                identifier: "preset.\(preset.rawValue)"
            ) {
                model.danmakuPreferences.apply(preset: preset)
            }
        }
        return menu("一键预设", subtitle: current?.shortTitle ?? "自定义", image: "sparkles", children: items)
    }

    private var lineSpacingActions: [UIAction] {
        DanmakuPreferences.LineSpacing.allCases.map { spacing in
            action(
                spacing.title,
                state: preferences.lineSpacing == spacing ? .on : .off,
                keepsPresented: true,
                identifier: "lineSpacing.\(spacing.rawValue)"
            ) {
                model.danmakuPreferences.lineSpacing = spacing
            }
        }
    }

    private var lineSpacingMenu: UIMenu {
        menu("轨道行距", subtitle: preferences.lineSpacing.title, image: "arrow.up.and.down.text.horizontal", children: lineSpacingActions)
    }

    private var subtitleGuardAction: UIAction {
        action(
            "防挡底部字幕",
            subtitle: preferences.avoidsSubtitleArea ? "已开启" : "已关闭",
            state: preferences.avoidsSubtitleArea ? .on : .off,
            keepsPresented: true,
            identifier: "subtitleGuard"
        ) {
            model.danmakuPreferences.avoidsSubtitleArea.toggle()
        }
    }

    private var fontScaleMenu: UIMenu {
        let selected = preferences.fontScale
        let items = [0.80, 0.90, 1.00, 1.15, 1.30, 1.50].map { value in
            action(
                String(format: "%.2fx", value),
                state: abs(selected - value) < 0.001 ? .on : .off,
                keepsPresented: true,
                identifier: "fontScale.\(String(format: "%.2f", value))"
            ) {
                model.danmakuPreferences.fontScale = value
            }
        }
        return menu("字号", subtitle: String(format: "%.2fx", selected), image: "textformat.size", children: items)
    }

    private var opacityMenu: UIMenu {
        let selected = preferences.opacity
        let values = [0.25, 0.40, 0.55, 0.70, 0.85, 0.90, 1.00]
        let items = values.map { value in
            action(
                "\(Int((value * 100).rounded()))%",
                state: abs(selected - value) < 0.001 ? .on : .off,
                keepsPresented: true,
                identifier: "opacity.\(Int((value * 100).rounded()))"
            ) {
                model.danmakuPreferences.opacity = value
            }
        }
        return menu(
            "不透明度",
            subtitle: "\(Int((selected * 100).rounded()))%",
            image: "circle.lefthalf.filled",
            children: items
        )
    }

    private var densityMenu: UIMenu {
        let items = DanmakuPreferences.Density.allCases.map { density in
            action(density.title, state: preferences.density == density ? .on : .off, keepsPresented: true,
                   identifier: "density.\(density.rawValue)") {
                model.danmakuPreferences.density = density
            }
        }
        return menu("密度", subtitle: preferences.density.title, image: "rectangle.grid.1x2", children: items)
    }

    private var speedActions: [UIAction] {
        let selected = preferences.speedScale
        return [0.5, 0.75, 1.0, 1.25, 1.5, 2.0].map { value in
            action(String(format: "%.2fx", value),
                   state: abs(selected - value) < 0.001 ? .on : .off,
                   keepsPresented: true,
                   identifier: "speed.\(String(format: "%.2f", value))") {
                model.danmakuPreferences.speedScale = value
            }
        }
    }

    private var speedMenu: UIMenu {
        let selected = preferences.speedScale
        return menu("速度", subtitle: String(format: "%.2fx", selected), image: "speedometer", children: speedActions)
    }

    private var strokeActions: [UIAction] {
        let selected = preferences.strokeWidth
        return [0.0, 1.0, 2.0, 3.0, 4.0].map { value in
            action(value == 0 ? "关闭" : "\(Int(value)) pt",
                   state: abs(selected - value) < 0.001 ? .on : .off,
                   keepsPresented: true,
                   identifier: "stroke.\(Int(value))") {
                model.danmakuPreferences.strokeWidth = value
            }
        }
    }

    private var strokeMenu: UIMenu {
        let selected = preferences.strokeWidth
        return menu("描边", subtitle: selected == 0 ? "关闭" : "\(Int(selected)) pt",
                    image: "character", children: strokeActions)
    }

    private var weightActions: [UIAction] {
        DanmakuPreferences.Weight.allCases.map { weight in
            action(weight.title, state: preferences.fontWeight == weight ? .on : .off, keepsPresented: true,
                   identifier: "weight.\(weight.rawValue)") {
                model.danmakuPreferences.fontWeight = weight
            }
        }
    }

    private var weightMenu: UIMenu {
        menu("字重", subtitle: preferences.fontWeight.title, image: "bold", children: weightActions)
    }

    private var moreDisplayMenu: UIMenu {
        let children: [UIMenuElement]
        if keepsMenuPresented {
            children = [
                speedMenu, lineSpacingMenu, strokeMenu, weightMenu,
                colorAction, subtitleGuardAction, modeMenu,
            ]
        } else {
            // tvOS transport-bar menus keep at most two menu levels.
            children = [
                inlineGroup("速度", actions: speedActions),
                inlineGroup("轨道行距", actions: lineSpacingActions),
                inlineGroup("描边", actions: strokeActions),
                inlineGroup("字重", actions: weightActions),
                inlineGroup("显示开关", actions: [colorAction, subtitleGuardAction]),
                inlineGroup("显示模式", actions: modeActions),
            ]
        }
        return UIMenu(
            title: "更多显示",
            image: UIImage(systemName: "slider.horizontal.3"),
            identifier: .init("doki.danmaku.more"),
            children: children
        )
    }

    private func inlineGroup(_ title: String, actions: [UIAction]) -> UIMenu {
        UIMenu(
            title: title,
            identifier: .init("doki.danmaku.group.\(title)"),
            options: .displayInline,
            children: actions
        )
    }

    private var colorAction: UIAction {
        action(
            "彩色弹幕",
            subtitle: preferences.showsColor ? "已开启" : "已关闭",
            state: preferences.showsColor ? .on : .off,
            keepsPresented: true
        ) {
            model.danmakuPreferences.showsColor.toggle()
        }
    }

    private var areaMenu: UIMenu {
        let items = DanmakuPreferences.Area.allCases.map { area in
            action(area.title, state: preferences.area == area ? .on : .off, keepsPresented: true,
                   identifier: "area.\(area.rawValue)") {
                model.danmakuPreferences.area = area
            }
        }
        return menu("显示区域", subtitle: preferences.area.title, image: "rectangle.inset.filled", children: items)
    }

    private var modeActions: [UIAction] {
        let modes: [(String, Bool, WritableKeyPath<DanmakuPreferences, Bool>)] = [
            ("滚动", preferences.showsScroll, \.showsScroll),
            ("顶部", preferences.showsTop, \.showsTop),
            ("底部", preferences.showsBottom, \.showsBottom)
        ]
        var items = modes.enumerated().map { index, mode in
            let (title, isOn, keyPath) = mode
            return action(title, state: isOn ? .on : .off, keepsPresented: true, identifier: "mode.\(index)") {
                model.danmakuPreferences[keyPath: keyPath].toggle()
            }
        }
        items.append(action(
            "刷屏重复合并",
            subtitle: "2.5 秒内同类内容保留前 5 条",
            state: preferences.deduplicateBurst ? .on : .off,
            keepsPresented: true,
            identifier: "mode.dedup"
        ) {
            model.danmakuPreferences.deduplicateBurst.toggle()
        })
        items.append(action(
            "密集时允许重叠",
            subtitle: "轨道满时不丢弃新弹幕",
            state: preferences.allowOverlap ? .on : .off,
            keepsPresented: true,
            identifier: "mode.overlap"
        ) {
            model.danmakuPreferences.allowOverlap.toggle()
        })
        let regexCount = preferences.regexRules.filter(\.enabled).count
        items.append(disabled(
            "正则屏蔽规则（\(regexCount) 条启用）",
            subtitle: "可在 设置 → 弹幕 中编辑规则"
        ))
        return items
    }

    private var modeMenu: UIMenu {
        let modes: [(String, Bool)] = [
            ("滚动", preferences.showsScroll),
            ("顶部", preferences.showsTop),
            ("底部", preferences.showsBottom)
        ]
        let active = modes.filter(\.1).map(\.0)
        return menu(
            "显示模式",
            subtitle: active.isEmpty ? "全部关闭" : active.joined(separator: " · "),
            image: "text.alignleft",
            children: modeActions
        )
    }

    private var offsetMenu: UIMenu {
        let selected = offsetSeconds
        var items: [UIMenuElement] = [-30.0, -10.0, -5.0, -2.0, -1.0, -0.5, 0.0, 0.5, 1.0, 2.0, 5.0, 10.0, 30.0].map { value in
            action(
                String(format: "%+.1f s", value),
                state: abs(selected - value) < 0.001 ? .on : .off,
                keepsPresented: true,
                identifier: "offset.\(String(format: "%.1f", value))"
            ) {
                setOffset(value)
            }
        }
        if let onCustomOffset {
            items.append(action(
                "自定义偏移秒数…",
                subtitle: "支持 -300 至 +300 秒",
                image: "keyboard",
                keepsPresented: false,
                identifier: "offset.custom"
            ) { onCustomOffset() })
        }
        return menu(
            "时间偏移",
            subtitle: String(format: "%+.1f s", selected),
            image: "clock.arrow.circlepath",
            children: items
        )
    }

    private var textConversionMenu: UIMenu {
        let selected = preferences.textConversion
        let items = DanmakuTextConversion.allCases.map { conversion in
            action(conversion.title, state: selected == conversion ? .on : .off, keepsPresented: true,
                   identifier: "conversion.\(conversion.rawValue)") {
                model.danmakuPreferences.textConversion = conversion
            }
        }
        return menu(
            "文本转换",
            subtitle: selected.title,
            image: "character.book.closed",
            children: items
        )
    }

    private func trackedSources(episode: Episode) -> [DanmakuSource] {
        let counts = model.timeline(for: episode)?.sourceCounts ?? [:]
        return DanmakuSource.known.filter { source in
            (counts[source] ?? 0) > 0
                || !preferences.isSourceEnabled(source)
                || abs(preferences.sourceOffsetSeconds(source)) >= 0.05
                || DanmakuSource.known.allSatisfy { (counts[$0] ?? 0) == 0 }
        }
    }

    private func perSourceShiftMenu(episode: Episode) -> UIMenu? {
        let sources = trackedSources(episode: episode)
        guard !sources.isEmpty else { return nil }
        let groups: [UIMenuElement] = sources.map { source in
            let preference = preferences.sourcePreference(for: source)
            let shiftItems: [UIAction] = [-5.0, -2.0, -1.0, -0.5, 0.0, 0.5, 1.0, 2.0, 5.0].map { value in
                action(
                    String(format: "%+.1f s", value),
                    state: abs(preference.offsetSeconds - value) < 0.05 ? .on : .off,
                    keepsPresented: true,
                    identifier: "source.\(source.rawValue).offset.\(String(format: "%.1f", value))"
                ) {
                    model.danmakuPreferences.setSourceOffset(source, value)
                }
            }
            return inlineGroup(source.title, actions: shiftItems)
        }
        let menu = UIMenu(
            title: "逐来源偏移",
            image: UIImage(systemName: "clock.arrow.circlepath"),
            identifier: .init("doki.danmaku.menu.逐来源偏移"),
            children: groups
        )
        menu.subtitle = "按来源微调时间轴"
        return menu
    }

    private func sourceMenu(episode: Episode) -> UIMenu {
        let counts = model.timeline(for: episode)?.sourceCounts ?? [:]
        let sources = trackedSources(episode: episode)
        var items: [UIMenuElement] = sources.map { source in
            let preference = preferences.sourcePreference(for: source)
            let count = counts[source] ?? 0
            let shift = abs(preference.offsetSeconds) < 0.05
                ? nil
                : String(format: "%+.1f s", preference.offsetSeconds)
            let subtitle = [
                count > 0 ? "\(count) 条" : nil,
                shift,
            ].compactMap { $0 }.joined(separator: " · ")
            return action(
                source.title,
                subtitle: subtitle.isEmpty ? nil : subtitle,
                state: preference.enabled ? .on : .off,
                keepsPresented: true,
                identifier: "source.\(source.rawValue)"
            ) {
                model.setPlayerDanmakuSourceEnabled(source, !model.danmakuPreferences.isSourceEnabled(source), for: episode)
            }
        }
        if keepsMenuPresented, !sources.isEmpty {
            let perSourceShiftMenus: [UIMenuElement] = sources.map { source in
                let preference = preferences.sourcePreference(for: source)
                let shift = abs(preference.offsetSeconds) < 0.05
                    ? "同步"
                    : String(format: "%+.1f s", preference.offsetSeconds)
                let shiftItems = [-5.0, -2.0, -1.0, -0.5, 0.0, 0.5, 1.0, 2.0, 5.0].map { value in
                    action(
                        String(format: "%+.1f s", value),
                        state: abs(preference.offsetSeconds - value) < 0.05 ? .on : .off,
                        keepsPresented: true,
                        identifier: "source.\(source.rawValue).offset.\(String(format: "%.1f", value))"
                    ) {
                        model.danmakuPreferences.setSourceOffset(source, value)
                    }
                }
                return menu(source.title, subtitle: shift, image: "clock", children: shiftItems)
            }
            items.append(menu("逐来源偏移", subtitle: "按来源微调时间轴", image: "clock.arrow.circlepath", children: perSourceShiftMenus))
        }
        let enabled = sources.filter { preferences.isSourceEnabled($0) }.count
        let totalCount = counts.values.reduce(0, +)
        let subtitle = totalCount > 0
            ? "共 \(totalCount) 条 · \(enabled)/\(sources.count) 个来源"
            : "\(enabled)/\(sources.count) 个来源"
        return menu(
            "来源",
            subtitle: subtitle,
            image: "square.stack.3d.up",
            children: items.isEmpty ? [disabled("本集暂无来源")] : items
        )
    }

    private var matchingChildren: [UIMenuElement] {
        guard let episode else { return [] }
        var items: [UIMenuElement] = []
        let mapping = model.mapping(for: episode.id)
        if let mapping {
            items.append(disabled("当前：\(mapping.title)", subtitle: mapping.provenance))
        } else {
            items.append(disabled("未匹配弹幕库", subtitle: "按 Bangumi 条目与正片集号查找"))
        }

        let candidates = model.danmakuCandidates(for: episode)
        if !candidates.isEmpty {
            items.append(UIMenu(title: "候选（\(candidates.count)）", identifier: .init("doki.danmaku.candidates"), children: candidates.prefix(20).map { candidate in
                candidateAction(candidate, episode: episode,
                                isCurrent: mapping?.danmakuEpisodeID == candidate.danmakuEpisodeID)
            }))
        } else if let error = model.danmakuErrors[episode.id], !error.isEmpty {
            items.append(disabled(error, subtitle: "视频可以继续播放"))
        } else {
            items.append(disabled("没有候选", subtitle: mapping == nil ? "重新搜索本集" : "重新加载弹幕"))
        }

        items.append(action(mapping == nil ? "重新搜索本集" : "重新加载弹幕", image: "arrow.clockwise", keepsPresented: true, identifier: "matching.refresh") {
            onRefresh()
        })
        if let onKeywordSearch {
            items.append(action("按关键词搜索弹幕库…", image: "magnifyingglass", keepsPresented: false, identifier: "matching.keywordSearch") {
                onKeywordSearch()
            })
        }
        if mapping != nil {
            var changeChildren: [UIMenuElement] = []
            if model.isDanmakuLoading(episode) {
                changeChildren.append(disabled("正在搜索候选…"))
            } else if let error = model.danmakuErrors[episode.id], !error.isEmpty {
                changeChildren.append(disabled(error))
            } else if !candidates.isEmpty {
                changeChildren.append(disabled("当前 \(candidates.count) 个候选", subtitle: "按返回可在“候选”中选择"))
            }
            changeChildren.append(action("重新搜索候选", image: "magnifyingglass", keepsPresented: true, identifier: "matching.research") { onSearchCandidates() })
            changeChildren.append(action("取消弹幕匹配", image: "xmark", attributes: .destructive, keepsPresented: false, identifier: "matching.clear") {
                model.clearDanmakuMapping(for: episode)
            })
            items.append(UIMenu(title: "更改匹配", identifier: .init("doki.danmaku.更改匹配"), children: changeChildren))
        }
        return items
    }

    private func candidateAction(_ candidate: DanmakuCandidate, episode: Episode,
                                 isCurrent: Bool) -> UIAction {
        let symbol: String
        if candidate.isRecommended {
            symbol = "checkmark.circle.fill"
        } else if candidate.confidence == .conflict {
            symbol = "xmark.circle.fill"
        } else {
            symbol = "clock"
        }
        let item = action(candidate.title, subtitle: candidate.detail, image: symbol,
                          state: isCurrent ? .on : .off, keepsPresented: true, identifier: "candidate.\(candidate.danmakuEpisodeID)") {
            model.confirmDanmaku(candidate, for: episode)
        }
        if candidate.isRecommended {
            item.image = UIImage(systemName: symbol)?.withTintColor(.systemGreen, renderingMode: .alwaysOriginal)
        } else if candidate.confidence == .conflict {
            item.image = UIImage(systemName: symbol)?.withTintColor(.systemRed, renderingMode: .alwaysOriginal)
        }
        return item
    }

    private func action(
        _ title: String,
        subtitle: String? = nil,
        image: String? = nil,
        attributes: UIMenuElement.Attributes = [],
        state: UIMenuElement.State = .off,
        keepsPresented: Bool = false,
        identifier: String? = nil,
        handler: @escaping @MainActor () -> Void
    ) -> UIAction {
        var attrs = attributes
        if keepsPresented, self.keepsMenuPresented { attrs.insert(.keepsMenuPresented) }
        let item = UIAction(
            title: title,
            image: image.flatMap(UIImage.init(systemName:)),
            identifier: .init("doki.danmaku.action.\(identifier ?? title)"),
            attributes: attrs,
            state: state
        ) { _ in
            handler()
            onChanged()
        }
        item.subtitle = subtitle
        return item
    }

    private func disabled(_ title: String, subtitle: String? = nil) -> UIAction {
        let item = UIAction(title: title, attributes: .disabled) { _ in }
        item.subtitle = subtitle
        return item
    }

    private func menu(
        _ title: String,
        subtitle: String?,
        image: String?,
        children: [UIMenuElement]
    ) -> UIMenu {
        let menu = UIMenu(
            title: title,
            image: image.flatMap(UIImage.init(systemName:)),
            identifier: .init("doki.danmaku.menu.\(title)"),
            options: [],
            children: children
        )
        menu.subtitle = subtitle
        return menu
    }
}
