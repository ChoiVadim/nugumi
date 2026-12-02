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
}
