import XCTest

@testable import Gizmate

/// A dock button dragged along its column: where it lands, who steps aside, the order written.
final class DockReorderTests: XCTestCase {
    func testLandsOnTheNearestSlotAndStopsAtTheEnds() {
        XCTAssertEqual(DockReorder.target(from: 1, travel: 17, pitch: 36, count: 4), 1)
        XCTAssertEqual(DockReorder.target(from: 1, travel: 19, pitch: 36, count: 4), 2)
        XCTAssertEqual(DockReorder.target(from: 1, travel: -40, pitch: 36, count: 4), 0)
        XCTAssertEqual(DockReorder.target(from: 1, travel: 500, pitch: 36, count: 4), 3)
        XCTAssertEqual(DockReorder.clamp(500, from: 1, count: 4, pitch: 36), 72)
        XCTAssertEqual(DockReorder.clamp(-500, from: 1, count: 4, pitch: 36), -36)
    }

    /// Carried down from 0 to 2: 1 and 2 step up; carried up from 3 to 1: 1 and 2 step down.
    func testOnlyTheButtonsPassedStepAside() {
        XCTAssertEqual((0..<4).map { DockReorder.shift($0, from: 0, to: 2) }, [0, -1, -1, 0])
        XCTAssertEqual((0..<4).map { DockReorder.shift($0, from: 3, to: 1) }, [0, 1, 1, 0])
        XCTAssertEqual((0..<4).map { DockReorder.shift($0, from: 2, to: 2) }, [0, 0, 0, 0])
    }

    /// Each button ends where it was drawn during the drag: its slot plus its step.
    func testTheOrderWrittenIsTheOrderDrawn() {
        let ids = ["a", "b", "c", "d"]
        for (from, to) in [(0, 2), (3, 1), (1, 3), (2, 0)] {
            let moved = DockReorder.moved(ids, from: from, to: to)
            XCTAssertEqual(moved[to], ids[from])
            for index in ids.indices where index != from {
                XCTAssertEqual(moved[index + Int(DockReorder.shift(index, from: from, to: to))], ids[index])
            }
        }
    }
}
