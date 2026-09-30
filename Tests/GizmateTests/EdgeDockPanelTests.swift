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

    func testShadowRoomPreservesVisibleDockGeometryAcrossResizes() {
        let root = DockContentView(frame: NSRect(x: 0, y: 0, width: 568, height: 648))
        let host = NSView()
        root.addSubview(host)
        root.shadowMargin = 64
        XCTAssertEqual(host.frame, NSRect(x: 64, y: 64, width: 440, height: 520))
        root.setFrameSize(NSSize(width: 600, height: 700))
        XCTAssertEqual(host.frame, NSRect(x: 64, y: 64, width: 472, height: 572))
        root.shadowMargin = 0
        XCTAssertEqual(host.frame, root.bounds)
    }

    func testRepeatedTabClickClosesSurfaceAndDifferentTabSwitches() {
        let opened = EdgeDockController.stateAfterTabClick("notes", in: .strip)
        XCTAssertEqual(opened, .expanded(itemID: "notes"))
        let closed = EdgeDockController.stateAfterTabClick("notes", in: opened)
        XCTAssertEqual(closed, .strip)
        XCTAssertEqual(EdgeDockController.stateAfterTabClick("notes", in: closed), opened)
        XCTAssertEqual(EdgeDockController.stateAfterTabClick("clipboard", in: opened),
                       .expanded(itemID: "clipboard"))
    }

    func testHoverDeliversLastMoveInThrottledBurst() async throws {
        let monitor = DockHoverMonitor()
        var delivered = 0
        monitor.onMove = { _ in delivered += 1 }
        monitor.fire()
        monitor.fire()
        monitor.fire()
        XCTAssertEqual(delivered, 1)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(delivered, 2, "A cursor stopping at the edge must still be detected")
        monitor.stop()
    }

    func testStoppingHoverCancelsPendingMove() async throws {
        let monitor = DockHoverMonitor()
        var delivered = 0
        monitor.onMove = { _ in delivered += 1 }
        monitor.fire()
        monitor.fire()
        monitor.stop()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(delivered, 1)
    }

    func testOnlyAnExpandedDockWaitsOnAModal() {
        XCTAssertFalse(EdgeDockController.waitsForModal(in: .hidden))
        XCTAssertFalse(EdgeDockController.waitsForModal(in: .strip), "a peek has asked nothing")
        XCTAssertTrue(EdgeDockController.waitsForModal(in: .expanded(itemID: "x")), "Rename… comes from here")
    }
}
