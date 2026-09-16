import AppKit
import XCTest
@testable import Gizmate

/// tester2, round 2: a consent card for some tester's run sat app-modal on
/// the third display, and every click on an edge tab went nowhere, on both
/// displays. AppKit delivers mouse events to the modal window alone unless a
/// panel says it works when modal, and the strip could not even hide, because
/// the pointer-left close waited on any modal for the sake of the dock's own
/// Rename… dialog. The two rules below are the whole fix.
@MainActor
final class EdgeDockPanelTests: XCTestCase {
    private let style: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]
    private let rect = NSRect(x: 0, y: 0, width: 380, height: 520)

    func testADockPanelTakesClicksWhileSomethingElseRunsModally() {
        // `defer: true`: the flag is what is under test, not a window on screen.
        let dock = EdgeDockPanel(contentRect: rect, styleMask: style, backing: .buffered, defer: true)
        XCTAssertTrue(dock.worksWhenModal)

        let plain = NSPanel(contentRect: rect, styleMask: style, backing: .buffered, defer: true)
        XCTAssertFalse(plain.worksWhenModal, "the fixture discriminates: AppKit's default is no")
    }

    func testOnlyAnExpandedDockWaitsOnAModal() {
        XCTAssertFalse(EdgeDockController.waitsForModal(in: .hidden))
        XCTAssertFalse(EdgeDockController.waitsForModal(in: .strip), "a peek has asked nothing")
        XCTAssertTrue(EdgeDockController.waitsForModal(in: .expanded(itemID: "x")), "Rename… comes from here")
    }
}
