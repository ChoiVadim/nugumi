@testable import Gizmate
import XCTest

/// What the Ring page writes: a change there has to change the ring.
final class WebGizmoLayoutTests: XCTestCase {
    private func shipped() throws -> WebGizmoLayout {
        let json = """
        {"ring": ["explain", "rewrite", null, null,
                  {"folder": "Shots", "icon": "camera", "items": ["shot-area", "shot-draw"]},
                  "note", null,
                  {"folder": "More", "icon": "ellipsis.circle", "items": ["live", "*"]}],
         "left": ["ask"], "right": [], "top": []}
        """
        return try JSONDecoder().decode(WebGizmoLayout.self, from: Data(json.utf8))
    }

    /// Emptying a slot takes its gizmo off, or "*" in More brings it straight back.
    func testEmptyingASlotTakesItsGizmoOff() throws {
        var layout = try shipped()
        layout.setRing(.empty, at: 0, slotCount: 8)
        XCTAssertEqual(layout.ring[0], .empty)
        XCTAssertFalse(layout.ringIDs.contains("explain"))
        XCTAssertEqual(layout.off, ["explain"])
    }

    /// A gizmo lives in one place on the ring: picking it again moves it.
    func testPlacingAGizmoMovesItOutOfItsOldSlotAndFolder() throws {
        var layout = try shipped()
        layout.setRing(.gizmo("rewrite"), at: 2, slotCount: 8)
        XCTAssertEqual(layout.ring[1], .empty)
        XCTAssertEqual(layout.ring[2], .gizmo("rewrite"))
        XCTAssertEqual(layout.off, [], "rewrite is still on the ring")

        layout.setRing(.gizmo("live"), at: 3, slotCount: 8)
        XCTAssertEqual(layout.ring[7], .folder(name: "More", icon: "ellipsis.circle", items: ["*"]))
        XCTAssertEqual(layout.ring[3], .gizmo("live"))
    }

    /// Put on again, it is no longer taken off; "*" never lands in off.
    func testPlacingATakenOffGizmoPutsItBack() throws {
        var layout = try shipped()
        layout.setRing(.empty, at: 7, slotCount: 8)
        XCTAssertEqual(layout.off, ["live"])
        layout.setRing(.gizmo("live"), at: 6, slotCount: 8)
        XCTAssertEqual(layout.off, [])
    }

    // MARK: Dragging into and out of a fan

    private let more = WebGizmoLayout.RingEntry.folder(name: "More", icon: "ellipsis.circle", items: ["live", "*"])

    /// A slot's gizmo dropped in a fan ends at that position; its slot empties.
    func testASlotGizmoDroppedInAFanLandsAtThatPosition() throws {
        var layout = try shipped()
        layout.moveOnRing(from: .slot(0), to: .fan(7, 1), unnamed: ["gen-z", "summarize"], slotCount: 8)
        XCTAssertEqual(layout.ring[0], .empty)
        XCTAssertEqual(layout.ring[7], .folder(name: "More", icon: "ellipsis.circle", items: ["live", "explain", "*"]))
        XCTAssertEqual(layout.off, [])
    }

    /// Out of a fan onto a slot's gizmo: they trade places.
    func testAFanGizmoDroppedOnASlotTradesPlaces() throws {
        var layout = try shipped()
        layout.moveOnRing(from: .fan(7, 0), to: .slot(1), unnamed: [], slotCount: 8)
        XCTAssertEqual(layout.ring[1], .gizmo("live"))
        XCTAssertEqual(layout.ring[7], .folder(name: "More", icon: "ellipsis.circle", items: ["rewrite", "*"]))
    }

    /// Reordering in a fan; an unnamed gizmo moved there becomes named.
    func testReorderingInAFanNamesWhatItMoves() throws {
        var layout = try shipped()
        // Drawn: live, gen-z, summarize. Move summarize to the front.
        layout.moveOnRing(from: .fan(7, 2), to: .fan(7, 0), unnamed: ["gen-z", "summarize"], slotCount: 8)
        XCTAssertEqual(layout.ring[7], .folder(name: "More", icon: "ellipsis.circle", items: ["summarize", "live", "*"]))
        layout.moveOnRing(from: .fan(7, 0), to: .fan(7, 1), unnamed: ["gen-z"], slotCount: 8)
        XCTAssertEqual(layout.ring[7], more.without([]).with(["live", "summarize", "*"]))
    }

    /// A folder never goes into a fan.
    func testAFolderDroppedInAFanStaysPut() throws {
        var layout = try shipped()
        let before = layout
        layout.moveOnRing(from: .slot(4), to: .fan(7, 0), unnamed: [], slotCount: 8)
        XCTAssertEqual(layout, before)
    }

    /// A fan holds what fits; "*" fills only the room its named gizmos leave, so buttons never overlap.
    func testAFullFanLeavesTheRestOffTheRing() {
        XCTAssertEqual(RadialMenuLayoutPolicy.fanCapacity, 16) // README says 16
        let unnamed = (1...20).map { "g\($0)" }
        let fan = WebGizmos.fan(["live", "*"], unnamed: unnamed, known: Set(unnamed + ["live"]), capacity: 16)
        XCTAssertEqual(fan.count, 16)
        XCTAssertEqual(fan.prefix(2), ["live", "g1"])
        XCTAssertEqual(WebGizmos.fan(["a", "*", "b"], unnamed: ["x", "y"], known: ["a", "b", "x", "y"], capacity: 3), ["a", "x", "b"])
    }

    /// Clicking an empty place in a fan puts the chosen gizmo last in that folder, out of anywhere else.
    func testAGizmoPickedForAnEmptyFanPlaceJoinsTheFolder() throws {
        var layout = try shipped()
        layout.off = ["port-manager"]
        layout.addToFolder("explain", at: 7, slotCount: 8)
        layout.addToFolder("port-manager", at: 7, slotCount: 8)
        XCTAssertEqual(layout.ring[0], .empty)
        XCTAssertEqual(layout.ring[7], .folder(name: "More", icon: "ellipsis.circle", items: ["live", "*", "explain", "port-manager"]))
        XCTAssertEqual(layout.off, [])
    }

    /// The Tools page's switch: off takes a gizmo off the ring and the edges, on lets its own place bring it back.
    func testSwitchingAGizmoOffTakesItEverywhereOffAndOnBringsItBack() throws {
        var layout = try shipped()
        layout.setOn("explain", false, slotCount: 8)
        layout.setOn("ask", false, slotCount: 8)
        XCTAssertEqual(layout.ring[0], .empty)
        XCTAssertEqual(layout.left, [])
        XCTAssertEqual(layout.off, ["explain", "ask"])
        layout.setOn("ask", true, slotCount: 8)
        XCTAssertEqual(layout.off, ["explain"])
    }
}


private extension WebGizmoLayout.RingEntry {
    func with(_ items: [String]) -> Self {
        guard case .folder(let name, let icon, _) = self else { return self }
        return .folder(name: name, icon: icon, items: items)
    }
}
