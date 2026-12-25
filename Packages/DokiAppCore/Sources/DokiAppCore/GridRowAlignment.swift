import Foundation

/// Aligns paginated grid / multi-column list items to whole rows while more
/// pages are still available, preventing ragged trailing rows above a loading
/// footer when page sizes are not multiples of the current column count or when
/// client-side filtering removes entries.
///
/// Rules:
/// - When `hasMore == true`, `columns > 1`, and `items.count >= columns`,
///   trailing remainder items (`items.count % columns`) are held back in memory
///   until the next page arrives and completes the row.
/// - When `hasMore == false` (true end of list) or `items.count < columns`,
///   every available item is rendered so nothing is ever hidden or lost.
public enum GridRowAlignment {
    /// Returns the number of items that should currently be rendered.
    public static func visibleCount(
        totalCount: Int,
        columns: Int,
        hasMore: Bool
    ) -> Int {
        guard totalCount > 0 else { return 0 }
        let cols = max(1, columns)
        guard hasMore, cols > 1, totalCount >= cols else {
            return totalCount
        }
        return (totalCount / cols) * cols
    }

    /// Slices `items` to complete rows while `hasMore` is true.
    public static func visibleItems<Element>(
        _ items: [Element],
        columns: Int,
        hasMore: Bool
    ) -> [Element] {
        let count = visibleCount(totalCount: items.count, columns: columns, hasMore: hasMore)
        if count == items.count {
            return items
        }
        return Array(items.prefix(count))
    }

    /// Returns how many trailing items are currently buffered awaiting the next page.
    public static func bufferedRemainderCount(
        totalCount: Int,
        columns: Int,
        hasMore: Bool
    ) -> Int {
        totalCount - visibleCount(totalCount: totalCount, columns: columns, hasMore: hasMore)
    }

    /// Computes trigger IDs near the end of the *visible* items so pagination
    /// fires when the user scrolls into the last `preloadRows` visible rows,
    /// rather than relying on buffered remainder items that are not mounted yet.
    public static func nearEndIDs<Element: Identifiable>(
        in visibleItems: [Element],
        columns: Int,
        preloadRows: Int = 2
    ) -> Set<Element.ID> {
        let cols = max(1, columns)
        let window = max(cols * max(1, preloadRows), 4)
        return Set(visibleItems.suffix(window).map(\.id))
    }
}
