import AppKit
import XCTest
@testable import Gizmate

/// The two looks: Glass (floating, the default) and Black (flush with the bezel).
@MainActor
final class DockStyleTests: XCTestCase {
    private let screen = NSRect(x: 0, y: 0, width: 1512, height: 982)
    private let visible = NSRect(x: 0, y: 0, width: 1512, height: 950)

    func testGlassIsTheDefaultAndAChoiceIsKept() {
        let defaults = UserDefaults(suiteName: "test.dockStyle.\(UUID())")!
        XCTAssertEqual(DockStore(defaults: defaults).style, .glass)
        let store = DockStore(defaults: defaults)
        var changes = 0
        store.onChange = { changes += 1 }
        store.setStyle(.black)
        store.setStyle(.black)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(DockStore(defaults: defaults).style, .black)
    }

    /// Every display by default; a choice is kept, and only that display has edges.
    func testDisplaysDefaultToAllAndAChoiceIsKept() throws {
        let defaults = UserDefaults(suiteName: "test.dockDisplays.\(UUID())")!
        XCTAssertEqual(DockStore(defaults: defaults).displays, .all)
        DockStore(defaults: defaults).setDisplays(.builtin)
        XCTAssertEqual(DockStore(defaults: defaults).displays, .builtin)
        let screens = NSScreen.screens
        try XCTSkipIf(screens.isEmpty, "no display")
        XCTAssertTrue(screens.allSatisfy(DockDisplays.all.allows))
        XCTAssertTrue(DockDisplays.main.allows(screens[0]))
        XCTAssertFalse(screens.dropFirst().contains(where: DockDisplays.main.allows))
    }

    /// The buttons stand off the bezel, centred, and the panel sits beside
    /// them on the screen's side of them, centred on them.
    func testFloatingSideKeepsButtonsOffTheBezelAndThePanelBesideThem() {
        let column = DockGeometry.orbColumnFrame(edge: .right, count: 3, screenFrame: screen, visibleFrame: visible)
        XCTAssertEqual(column.maxX, screen.maxX - DockGeometry.floatInset)
        XCTAssertEqual(column.height, 3 * DockGeometry.orbSize + 2 * DockGeometry.orbSpacing)
        XCTAssertEqual(column.midY, screen.midY)
        let panel = DockGeometry.floatingPanelFrame(edge: .right, column: column,
                                                    contentSize: DockGeometry.sideContentSize, visibleFrame: visible)
        XCTAssertEqual(panel.maxX, column.minX - DockGeometry.floatGap)
        XCTAssertEqual(panel.midY, column.midY)
        XCTAssertEqual(panel.size, DockGeometry.sideContentSize)

        let left = DockGeometry.orbColumnFrame(edge: .left, count: 3, screenFrame: screen, visibleFrame: visible)
        XCTAssertEqual(left.minX, DockGeometry.floatInset)
        XCTAssertEqual(DockGeometry.floatingPanelFrame(edge: .left, column: left, contentSize: DockGeometry.sideContentSize,
                                                       visibleFrame: visible).minX, left.maxX + DockGeometry.floatGap)
    }

    /// A short screen: the panel shrinks to fit inside the visible frame rather than running off it.
    func testFloatingPanelStaysInsideAShortScreen() {
        let short = NSRect(x: 0, y: 0, width: 1280, height: 400)
        let column = DockGeometry.orbColumnFrame(edge: .right, count: 2, screenFrame: short, visibleFrame: short)
        let panel = DockGeometry.floatingPanelFrame(edge: .right, column: column,
                                                    contentSize: DockGeometry.sideContentSize, visibleFrame: short)
        XCTAssertGreaterThanOrEqual(panel.minY, short.minY + DockGeometry.floatInset)
        XCTAssertLessThanOrEqual(panel.maxY, short.maxY - DockGeometry.floatInset)
    }

    /// The top panel hangs under the menu bar with a gap, centred on the notch, never off the screen.
    func testFloatingTopHangsUnderTheMenuBar() {
        let notch = NSRect(x: 656, y: 950, width: 200, height: 32)
        let frame = DockGeometry.floatingTopFrame(contentSize: NSSize(width: 596, height: 320),
                                                  screenFrame: screen, notch: notch, menuBarHeight: 32)
        XCTAssertEqual(frame.maxY, screen.maxY - 32 - DockGeometry.topFloatGap)
        XCTAssertEqual(frame.midX, notch.midX)
        let edgeNotch = NSRect(x: 1400, y: 950, width: 100, height: 32)
        let clamped = DockGeometry.floatingTopFrame(contentSize: NSSize(width: 596, height: 320),
                                                    screenFrame: screen, notch: edgeNotch, menuBarHeight: 32)
        XCTAssertEqual(clamped.maxX, screen.maxX - DockGeometry.floatInset)
    }

    /// Black has no material: one fill, cut to the flared shape when it has one.
    func testSolidHostIsAFlatFillInItsShape() {
        let host = GlassHostView(frame: NSRect(x: 0, y: 0, width: 46, height: 150), cornerRadius: 10,
                                 tintColor: nil, style: .regular,
                                 cornerPath: { CGPath(rect: $0.insetBy(dx: 2, dy: 2), transform: nil) },
                                 liquidGlass: true, solidColor: .black)
        XCTAssertEqual(host.layer?.backgroundColor, NSColor.black.cgColor)
        XCTAssertEqual(host.subviews, [host.contentView])
        host.setFrameSize(NSSize(width: 46, height: 300))
        XCTAssertEqual((host.layer?.mask as? CAShapeLayer)?.path?.boundingBox, CGRect(x: 2, y: 2, width: 42, height: 296))
    }
}
