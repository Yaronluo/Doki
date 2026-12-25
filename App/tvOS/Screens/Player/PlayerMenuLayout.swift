import UIKit

/// Keep inline groups in one scrollable system list, without range pagination.
@MainActor
enum PlayerMenuLayout {
    struct Section {
        let title: String?
        let elements: [UIMenuElement]
    }

    static func sections(_ menu: UIMenu) -> [Section] {
        var result: [Section] = []
        var pending: [UIMenuElement] = []
        func flush() {
            if !pending.isEmpty { result.append(Section(title: nil, elements: pending)); pending = [] }
        }
        for element in menu.children {
            if let action = element as? UIAction, action.attributes.contains(.hidden) { continue }
            if let child = element as? UIMenu, child.options.contains(.displayInline) {
                flush()
                for section in sections(child) {
                    result.append(Section(title: section.title ?? (child.title.isEmpty ? nil : child.title),
                                          elements: section.elements))
                }
            } else { pending.append(element) }
        }
        flush()
        return result
    }
}
