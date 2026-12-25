import XCTest
@testable import Doki
@testable import DokiAppCore

final class TVWallNavigationTests: XCTestCase {
    func testTrailingHoldCannotAccumulateTapsOrCompleteBeforeThreshold() {
        var hold = TVWallEdgeHold()
        hold.begin("last", at: 10)
        XCTAssertLessThan(hold.advance(at: 10.3), 1)
        XCTAssertFalse(hold.completed)
        hold.cancel()
        XCTAssertEqual(hold.advance(at: 11), 0)
        hold.begin("other-last", at: 12)
        XCTAssertLessThan(hold.advance(at: 12.4), 1)
        XCTAssertEqual(hold.itemID, "other-last")
        hold.begin("stale", at: 10)
        XCTAssertEqual(hold.itemID, "other-last")
        XCTAssertEqual(hold.advance(at: 12.8), 1)
        XCTAssertTrue(hold.completed)
        hold.cancel()
        XCTAssertFalse(hold.completed)
        XCTAssertNil(hold.itemID)
    }
    func testEveryVerticalCommandVisitsTheAdjacentRow() {
        let wall = TVWallNavigation(rows: [["hero"], ["a0", "a1", "a2"], ["b0", "b1"], ["c0", "c1", "c2"]])
        XCTAssertEqual(wall.destination(from: "a1", direction: .down), .item("b1"))
        XCTAssertEqual(wall.destination(from: "b1", direction: .down), .item("c1"))
        XCTAssertEqual(wall.destination(from: "c1", direction: .up), .item("b1"))
        XCTAssertEqual(wall.destination(from: "b1", direction: .up), .item("a1"))
        XCTAssertEqual(wall.destination(from: "a2", direction: .down), .item("b1"))
        XCTAssertEqual(wall.destination(from: "a1", direction: .up), .item("hero"))
    }
    func testVerticalMoveUsesVisibleColumnAfterHorizontalScrolling() {
        let wall = TVWallNavigation(rows: [(0..<10).map { "a\($0)" }, (0..<8).map { "b\($0)" }], leftColumns: [0: 4, 1: 2])
        XCTAssertEqual(wall.destination(from: "a6", direction: .down), .item("b4"))
        XCTAssertEqual(wall.destination(from: "b4", direction: .up), .item("a6"))
    }
    func testEdgesHaveExplicitDestinationsAndStaleIdentityDoesNotMove() {
        let wall = TVWallNavigation(rows: [["a", "b"], ["c"]])
        XCTAssertEqual(wall.destination(from: "a", direction: .left), .boundary(.left))
        XCTAssertEqual(wall.destination(from: "a", direction: .up), .boundary(.up))
        XCTAssertEqual(wall.destination(from: "b", direction: .right), .boundary(.right))
        XCTAssertEqual(wall.destination(from: "c", direction: .down), .boundary(.down))
        XCTAssertNil(wall.destination(from: "removed", direction: .down))
    }
    func testControlRowsRestoreTheirOwnPositionInsteadOfUsingPosterColumns() {
        let wall = TVWallNavigation(rows: [["mon", "tue", "wed"], ["a", "b", "c"], ["d", "e"]],
            columnRows: [1, 2], rememberedColumns: [0: 2, 1: 0])
        XCTAssertEqual(wall.destination(from: "wed", direction: .down), .item("a"))
        XCTAssertEqual(wall.destination(from: "a", direction: .up), .item("wed"))
        XCTAssertEqual(wall.destination(from: "b", direction: .down), .item("e"))
    }
}
