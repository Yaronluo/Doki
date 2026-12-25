import SwiftUI
import DokiCore
import DokiUI
import UIKit
import DokiAppCore

@MainActor extension TVWallItem {
    static func poster(_ subject: Subject, prefix: String, width: CGFloat = 230,
                       fraction: Double? = nil, detail: String? = nil, rating: Double? = nil,
                       focusRing: Color? = nil,
                       menu: [TVWallCommand] = [], select: @escaping () -> Void) -> Self {
        Self(id: "\(prefix)-\(subject.id)", label: subject.title, poster: true, previewSubjectID: subject.id, menu: menu, revision: AnyHashable(subject),
             content: { _ in AnyView(DokiPosterTile(subject: subject, fraction: fraction,
                                                  watched: subject.followState == .completed, width: width,
                                                  detail: detail, rating: rating, focusRing: focusRing)) }, select: select)
    }
    static func control(_ id: String, title: String, symbol: String? = nil,
                        selected: Bool = false, select: @escaping () -> Void) -> Self {
        Self(id: id, label: title, content: { focused in
            AnyView(TVSurfacePill(
                title: title,
                symbol: symbol,
                selected: selected,
                focused: focused,
                fillsWidth: true
            ))
        }, select: select)
    }
}

extension AppModel {
    func wallIsActive(_ tab: AppTab) -> Bool {
        guard selectedTab == tab, !navigationExpanded, playerRoute == nil else { return false }
        switch tab {
        case .discover: return discoverPath.isEmpty
        case .catalog: return catalogPath.isEmpty
        case .library: return libraryPath.isEmpty
        case .calendar: return calendarPath.isEmpty
        case .search: return searchPath.isEmpty
        case .profile: return profilePath.isEmpty
        case .settings: return settingsPath.isEmpty
        }
    }
    func wallBoundary(_ direction: TVWallNavigation.Direction) {
        if direction == .left || direction == .up {
            let reduced = UIAccessibility.isReduceMotionEnabled || ProcessInfo.processInfo.arguments.contains("--demo-reduce-motion")
            withAnimation(reduced ? nil : .spring(response: 0.42, dampingFraction: 0.88)) { navigationExpanded = true }
        }
    }
}
