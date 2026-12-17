import AppKit
import XCTest

@testable import Gizmate

/// The floating window is the glass plus a margin its shadow draws in: every frame a page or
/// layout.json sees is the glass's, and a bare overlay has no margin at all.
@MainActor
final class WebGizmoPanelTests: XCTestCase {
    func testSurfaceIsTheGlassAndRoundTrips() throws {
        try XCTSkipIf(NSClassFromString("NSGlassEffectView") == nil, "Liquid Glass only")
        let panel = WebGizmoPanel(content: NSView(), size: NSSize(width: 240, height: 200), bar: "Screenshot")
        XCTAssertEqual(panel.surface.size, NSSize(width: 240, height: 200 + WebGizmoPanel.barHeight))
        XCTAssertEqual(panel.frame.width, 240 + 2 * panel.margin)
        let spot = NSRect(x: 100, y: 300, width: 320, height: 180)
        panel.surface = spot
        XCTAssertEqual(panel.surface, spot)
        XCTAssertFalse(panel.hasShadow, "the glass draws its own; the window's was the dark outline")
        panel.close()
    }

    func testABareOverlayHasNoMargin() {
        let panel = WebGizmoPanel(content: NSView(), size: NSSize(width: 300, height: 100), glass: false)
        XCTAssertEqual(panel.margin, 0)
        XCTAssertEqual(panel.surface, panel.frame)
        XCTAssertFalse(panel.hasShadow)
        panel.close()
    }
}
