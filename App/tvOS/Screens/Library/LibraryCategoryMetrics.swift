import Foundation
import UIKit
import DokiAppCore

// MARK: - Category widths

/// Category chips are measured from their real strings instead of a default
/// frame. A three-digit count must never shrink the label into an ellipsis.
enum LibraryCategoryMetrics {
    static let titleFont = UIFont.systemFont(ofSize: 21, weight: .semibold)
    static let countFont = UIFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
    static let spacing: CGFloat = 8
    static let horizontalPadding: CGFloat = 18

    static func countText(_ count: Int) -> String {
        count > 999 ? "999+" : "\(max(0, count))"
    }

    static func width(title: String, count: Int) -> CGFloat {
        let titleWidth = (title as NSString).size(withAttributes: [.font: titleFont]).width
        // Sort chip passes count 0 and only needs the title width.
        guard count > 0 else {
            return ceil(titleWidth + horizontalPadding * 2 + 1)
        }
        let countWidth = (countText(count) as NSString).size(withAttributes: [.font: countFont]).width
        return ceil(titleWidth + spacing + countWidth + horizontalPadding * 2 + 1)
    }

    static func width(for filter: LibraryFilter, count: Int) -> CGFloat {
        width(title: filter.title, count: count)
    }
}
