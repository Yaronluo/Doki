import Foundation

/// Logical positions are independent of animated frames. One input produces
/// one destination; a short row clamps the screen column, never skips a row.
struct TVWallNavigation {
    enum Direction { case up, down, left, right }
    enum Destination: Equatable { case item(String), boundary(Direction) }
    var rows: [[String]] = []
    var leftColumns: [Int: Int] = [:]
    var columnRows: Set<Int>? = nil
    var rememberedColumns: [Int: Int] = [:]
    var resetEntryRows: Set<Int> = []

    func destination(from id: String, direction: Direction) -> Destination? {
        guard let row = rows.firstIndex(where: { $0.contains(id) }),
              let column = rows[row].firstIndex(of: id) else { return nil }
        switch direction {
        case .left, .right:
            let next = column + (direction == .left ? -1 : 1)
            return rows[row].indices.contains(next) ? .item(rows[row][next]) : .boundary(direction)
        case .up, .down:
            let next = row + (direction == .up ? -1 : 1)
            guard rows.indices.contains(next), !rows[next].isEmpty else { return .boundary(direction) }
            let preserveColumn = columnRows == nil || (columnRows!.contains(row) && columnRows!.contains(next))
            let screenColumn = max(0, column - (leftColumns[row] ?? 0))
            let proposed = resetEntryRows.contains(row) ? 0 : (preserveColumn ? (leftColumns[next] ?? 0) + screenColumn : (rememberedColumns[next] ?? 0))
            let index = min(proposed, rows[next].count - 1)
            return .item(rows[next][index])
        }
    }
}

extension TVWallNavigation.Direction: Equatable {}

/// Media-independent input state. A single continuous hold completes once;
/// release/cancellation discards elapsed time rather than accumulating taps.
struct TVWallEdgeHold {
    static let duration: TimeInterval = 0.72
    private(set) var itemID: String?
    private var startedAt: TimeInterval = 0
    private(set) var completed = false
    mutating func begin(_ id: String, at time: TimeInterval) {
        guard itemID == nil else { return }
        itemID = id; startedAt = time; completed = false
    }
    mutating func advance(at time: TimeInterval) -> Double {
        guard itemID != nil else { return 0 }
        if completed { return 1 }
        let progress = min(1, max(0, (time - startedAt) / Self.duration))
        completed = progress >= 1
        return progress
    }
    mutating func cancel() { itemID = nil; startedAt = 0; completed = false }
}
