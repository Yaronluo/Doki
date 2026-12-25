import SwiftUI
import UIKit
import DokiCore

enum CatalogMenuKind: String, Equatable, Sendable {
    case filter
    case sort
}

struct CatalogMenuRequest: Identifiable, Equatable {
    let id: UUID
    let kind: CatalogMenuKind

    init(kind: CatalogMenuKind, id: UUID = UUID()) {
        self.id = id
        self.kind = kind
    }
}

/// Native `UIMenu` content for the catalogue page. Condition changes apply
/// immediately (same contract as the iPhone/macOS menus); the wall shows the
/// applied conditions as removable chips below the header.
@MainActor
struct CatalogMenuBuilder {
    let query: CatalogLibraryQuery
    let currentYear: Int
    let onApply: (CatalogLibraryQuery) -> Void

    func menu(for kind: CatalogMenuKind) -> UIMenu {
        switch kind {
        case .filter: filterMenu()
        case .sort: sortMenu()
        }
    }

    private func sortMenu() -> UIMenu {
        let actions = query.availableSorts.map { sort in
            UIAction(
                title: sort.title,
                identifier: .init("doki.catalog.sort.\(sort.rawValue)"),
                state: query.sort == sort ? .on : .off
            ) { _ in
                var next = query
                next.sort = sort
                onApply(next)
            }
        }
        return UIMenu(title: "排序", identifier: .init("doki.catalog.sort"), children: actions)
    }

    private func filterMenu() -> UIMenu {
        var children: [UIMenuElement] = [
            formMenu(),
            tagMenu(),
            seasonMenu(),
            yearMenu(),
            ratingMenu(),
            votesMenu()
        ]
        var footer: [UIMenuElement] = [
            UIAction(
                title: "隐藏已追番",
                identifier: .init("doki.catalog.hideFollowed"),
                state: query.excludeFollowed ? .on : .off
            ) { _ in
                var next = query
                next.excludeFollowed.toggle()
                onApply(next)
            }
        ]
        if query.hasConditions {
            footer.append(UIAction(
                title: "重置全部筛选",
                identifier: .init("doki.catalog.reset"),
                attributes: .destructive
            ) { _ in
                onApply(.initial)
            })
        }
        children.append(UIMenu(
            title: "",
            identifier: .init("doki.catalog.footer"),
            options: .displayInline,
            children: footer
        ))
        return UIMenu(title: "筛选", identifier: .init("doki.catalog.filter"), children: children)
    }

    private func formMenu() -> UIMenu {
        var actions: [UIMenuElement] = [
            UIAction(
                title: "全部形式",
                identifier: .init("doki.catalog.form.all"),
                state: query.form == nil ? .on : .off
            ) { _ in
                var next = query
                next.form = nil
                onApply(next)
            }
        ]
        for form in CatalogLibraryForm.allCases {
            actions.append(UIAction(
                title: form.title,
                identifier: .init("doki.catalog.form.\(form.rawValue)"),
                state: query.form == form ? .on : .off
            ) { _ in
                var next = query
                next.form = form
                onApply(next)
            })
        }
        return UIMenu(
            title: "形式 · \(query.form?.title ?? "全部")",
            identifier: .init("doki.catalog.form"),
            children: actions
        )
    }

    private func tagMenu() -> UIMenu {
        var actions: [UIMenuElement] = [
            UIAction(
                title: "全部题材",
                identifier: .init("doki.catalog.tag.all"),
                state: query.tag == nil ? .on : .off
            ) { _ in
                var next = query
                next.tag = nil
                onApply(next)
            }
        ]
        for genre in CatalogGenres.all {
            actions.append(UIAction(
                title: genre,
                identifier: .init("doki.catalog.tag.\(genre)"),
                state: query.tag == genre ? .on : .off
            ) { _ in
                var next = query
                next.tag = query.tag == genre ? nil : genre
                onApply(next)
            })
        }
        return UIMenu(
            title: "题材 · \(query.tag ?? "全部")",
            identifier: .init("doki.catalog.tag"),
            children: actions
        )
    }

    private func seasonMenu() -> UIMenu {
        let summary = query.season.map(Self.seasonTitle) ?? "全部"
        var actions: [UIMenuElement] = [
            UIAction(
                title: "全部季度",
                identifier: .init("doki.catalog.season.all"),
                state: query.season == nil ? .on : .off
            ) { _ in
                var next = query
                next.season = nil
                onApply(next)
            }
        ]
        for season in CatalogLibrarySeason.allCases {
            actions.append(UIAction(
                title: Self.seasonTitle(season),
                identifier: .init("doki.catalog.season.\(season.rawValue)"),
                state: query.season == season ? .on : .off
            ) { _ in
                var next = query
                if next.season == season {
                    next.season = nil
                } else {
                    next.season = season
                    if next.year == nil { next.year = currentYear }
                }
                onApply(next)
            })
        }
        return UIMenu(
            title: "番季 · \(summary)",
            identifier: .init("doki.catalog.season"),
            children: actions
        )
    }

    private func yearMenu() -> UIMenu {
        var actions: [UIMenuElement] = [
            UIAction(
                title: "全部年份",
                identifier: .init("doki.catalog.year.all"),
                state: query.year == nil ? .on : .off
            ) { _ in
                var next = query
                next.year = nil
                next.season = nil
                onApply(next)
            }
        ]
        let groups = CatalogLibraryYears.groups(CatalogLibraryYears.options(currentYear: currentYear))
        for group in groups {
            let items = group.years.map { year in
                UIAction(
                    title: "\(year) 年",
                    identifier: .init("doki.catalog.year.\(year)"),
                    state: query.year == year ? .on : .off
                ) { _ in
                    var next = query
                    next.year = year
                    onApply(next)
                }
            }
            actions.append(UIMenu(
                title: group.title,
                identifier: .init("doki.catalog.year.decade.\(group.decade)"),
                children: items
            ))
        }
        return UIMenu(
            title: "年份 · \(query.year.map { "\($0)" } ?? "全部")",
            identifier: .init("doki.catalog.year"),
            children: actions
        )
    }

    private func ratingMenu() -> UIMenu {
        let options: [(String, Double?)] = [
            ("不限", nil),
            ("7.0+", 7.0),
            ("7.5+", 7.5),
            ("8.0+", 8.0),
            ("8.5+", 8.5)
        ]
        let actions = options.map { title, value in
            UIAction(
                title: title,
                identifier: .init("doki.catalog.rating.\(title)"),
                state: query.minimumRating == value ? .on : .off
            ) { _ in
                var next = query
                next.minimumRating = value
                onApply(next)
            }
        }
        let summary = query.minimumRating.map { String(format: "%.1f+", $0) } ?? "不限"
        return UIMenu(
            title: "最低评分 · \(summary)",
            identifier: .init("doki.catalog.rating"),
            children: actions
        )
    }

    private func votesMenu() -> UIMenu {
        let options: [(String, Int?)] = [
            ("不限", nil),
            ("100+", 100),
            ("500+", 500),
            ("1000+", 1000)
        ]
        let actions = options.map { title, value in
            UIAction(
                title: title,
                identifier: .init("doki.catalog.votes.\(title)"),
                state: query.minimumVotes == value ? .on : .off
            ) { _ in
                var next = query
                next.minimumVotes = value
                onApply(next)
            }
        }
        let summary = query.minimumVotes.map { "\($0)+" } ?? "不限"
        return UIMenu(
            title: "最少评分人数 · \(summary)",
            identifier: .init("doki.catalog.votes"),
            children: actions
        )
    }

    private static func seasonTitle(_ season: CatalogLibrarySeason) -> String {
        switch season {
        case .winter: "冬 1月"
        case .spring: "春 4月"
        case .summer: "夏 7月"
        case .fall: "秋 10月"
        }
    }
}

/// Hosts a hidden `UIButton.menu` anchor so UIKit presents the real tvOS menu
/// popup. The host never participates in hit testing or focus; the focus wall
/// remains the single owner of remote input while the system menu is open.
struct CatalogMenuAnchor: UIViewRepresentable {
    var request: CatalogMenuRequest?
    var makeMenu: (CatalogMenuKind) -> UIMenu
    var onDismiss: () -> Void

    func makeUIView(context: Context) -> CatalogMenuAnchorHost {
        let host = CatalogMenuAnchorHost()
        host.backgroundColor = .clear
        return host
    }

    func updateUIView(_ host: CatalogMenuAnchorHost, context: Context) {
        host.onDismiss = onDismiss
        host.sync(request: request, makeMenu: makeMenu)
    }
}

@MainActor
final class CatalogMenuAnchorHost: UIView {
    var onDismiss: (() -> Void)?
    private let button = CatalogMenuButton(type: .custom)
    private var presentedID: UUID?
    private var pending: (id: UUID, menu: UIMenu)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        button.backgroundColor = .clear
        button.tintColor = .clear
        button.isAccessibilityElement = false
        button.showsMenuAsPrimaryAction = true
        button.preferredMenuElementOrder = .fixed
        button.onMenuEnded = { [weak self] in self?.menuDidEnd() }
        addSubview(button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, let pending { schedulePresent(pending) }
    }

    func sync(request: CatalogMenuRequest?, makeMenu: (CatalogMenuKind) -> UIMenu) {
        guard let request else { return }
        guard presentedID != request.id, pending?.id != request.id else { return }
        let item = (id: request.id, menu: makeMenu(request.kind))
        pending = item
        guard window != nil else { return }
        schedulePresent(item)
    }

    private func schedulePresent(_ item: (id: UUID, menu: UIMenu)) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let pending = self.pending, pending.id == item.id,
                  self.window != nil else { return }
            self.present(pending)
        }
    }

    private func present(_ item: (id: UUID, menu: UIMenu)) {
        pending = nil
        guard let window else { return }
        presentedID = item.id
        let focused = UIFocusSystem.focusSystem(for: window)?.focusedItem as? UIView
        var anchor = CGRect(x: bounds.midX, y: 96, width: 1, height: 1)
        if let focused, focused.window === window, focused.bounds.width > 0, focused.bounds.height > 0 {
            let rect = focused.convert(focused.bounds, to: self)
            anchor = CGRect(x: rect.midX, y: rect.minY, width: 1, height: 1)
        }
        button.frame = anchor
        button.menu = item.menu
        button.performPrimaryAction()
    }

    private func menuDidEnd() {
        presentedID = nil
        pending = nil
        button.menu = nil
        onDismiss?()
    }
}

private final class CatalogMenuButton: UIButton {
    var onMenuEnded: (() -> Void)?

    override var canBecomeFocused: Bool { false }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        let finish = { @MainActor [weak self] in self?.onMenuEnded?() }
        if let animator {
            animator.addCompletion { MainActor.assumeIsolated { finish() } }
        } else {
            finish()
        }
    }
}

enum CatalogGenres {
    static let all = [
        "日常", "恋爱", "科幻", "奇幻", "悬疑", "推理", "治愈", "搞笑",
        "战斗", "校园", "音乐", "运动", "冒险", "历史", "青春", "热血"
    ]
}
