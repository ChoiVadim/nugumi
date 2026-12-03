import AppKit
import XCTest
@testable import Gizmate

/// Pure geometry, so this is where the dock's real bugs are catchable without
/// ever opening a window. The two screens that matter are a MacBook with a
/// camera housing and everything else.
final class DockGeometryTests: XCTestCase {

    /// A 14" MacBook Pro: 1512x982 points, 74pt of notch-tall menu bar, with
    /// the housing occupying the middle 200pt.
    private let notchedFrame = NSRect(x: 0, y: 0, width: 1512, height: 982)
    private var notchedAuxLeft: NSRect { NSRect(x: 0, y: 982 - 74, width: 656, height: 74) }
    private var notchedAuxRight: NSRect { NSRect(x: 856, y: 982 - 74, width: 656, height: 74) }

    /// An external display: no housing, 24pt menu bar.
    private let plainFrame = NSRect(x: 0, y: 0, width: 2560, height: 1440)

    func testCompactStripKeepsIconsVisibleAndWithinAvailableWidth() {
        XCTAssertEqual(DockGeometry.stripIconSize(availableWidth: 8), 7)
        XCTAssertEqual(DockGeometry.stripIconSize(availableWidth: 24), 11)
        XCTAssertEqual(DockGeometry.stripIconSize(availableWidth: 40), 15)
        var previous: CGFloat = 0
        for width in 0...80 {
            let size = DockGeometry.stripIconSize(availableWidth: CGFloat(width))
            XCTAssertLessThanOrEqual(size, CGFloat(width))
            XCTAssertLessThanOrEqual(size, 15)
            XCTAssertGreaterThanOrEqual(size, previous)
            previous = size
        }
    }

    // MARK: - Notch

    func testNotchRectSitsBetweenTheAuxiliaryAreas() {
        let rect = DockGeometry.notchRect(
            screenFrame: notchedFrame,
            menuBarHeight: 74,
            auxLeft: notchedAuxLeft,
            auxRight: notchedAuxRight
        )

        XCTAssertEqual(rect.minX, 656)
        XCTAssertEqual(rect.maxX, 856)
        XCTAssertEqual(rect.width, 200)
        XCTAssertEqual(rect.maxY, notchedFrame.maxY)
        XCTAssertEqual(rect.height, 74)
    }

    func testScreenWithoutHousingGetsAVirtualNotch() {
        let rect = DockGeometry.notchRect(
            screenFrame: plainFrame,
            menuBarHeight: 24,
            auxLeft: nil,
            auxRight: nil
        )

        XCTAssertEqual(rect.width, DockGeometry.virtualNotchWidth)
        XCTAssertEqual(rect.midX, plainFrame.midX, "the fake notch is centred like a real one")
        XCTAssertEqual(rect.maxY, plainFrame.maxY)
        XCTAssertEqual(rect.height, 24)
    }

    func testOneAuxiliaryAreaAloneFallsBackToVirtual() {
        // Not a shape macOS reports today, but half-answers must not produce a
        // negative-width notch.
        let rect = DockGeometry.notchRect(
            screenFrame: notchedFrame,
            menuBarHeight: 74,
            auxLeft: notchedAuxLeft,
            auxRight: nil
        )

        XCTAssertEqual(rect.width, DockGeometry.virtualNotchWidth)
    }

    func testNotchIsNeverNegativeWidth() {
        // Overlapping auxiliary areas would invert the gap.
        let rect = DockGeometry.notchRect(
            screenFrame: notchedFrame,
            menuBarHeight: 74,
            auxLeft: NSRect(x: 0, y: 908, width: 900, height: 74),
            auxRight: NSRect(x: 800, y: 908, width: 712, height: 74)
        )

        XCTAssertEqual(rect.width, DockGeometry.virtualNotchWidth)
    }

    // MARK: - Reveal zones

    func testTopRevealZoneIsTheHousingNotABandAroundIt() {
        let zone = DockGeometry.revealZone(
            for: .top,
            screenFrame: notchedFrame,
            menuBarHeight: 74,
            auxLeft: notchedAuxLeft,
            auxRight: notchedAuxRight
        )

        XCTAssertTrue(zone.contains(NSPoint(x: 756, y: 950)), "inside the housing")
        XCTAssertFalse(zone.contains(NSPoint(x: 756, y: 902)), "passing below it")
        XCTAssertFalse(zone.contains(NSPoint(x: 650, y: 910)), "passing beside it")
        XCTAssertEqual(zone.maxY, notchedFrame.maxY)
        XCTAssertFalse(zone.contains(NSPoint(x: 400, y: 950)), "Unrelated menu-bar items must not trigger it")
    }

    func testSideRevealZonesHugTheEdgeAndRunItsFullHeight() {
        let left = DockGeometry.revealZone(
            for: .left, screenFrame: plainFrame, menuBarHeight: 24, auxLeft: nil, auxRight: nil
        )
        let right = DockGeometry.revealZone(
            for: .right, screenFrame: plainFrame, menuBarHeight: 24, auxLeft: nil, auxRight: nil
        )

        XCTAssertEqual(left.minX, plainFrame.minX)
        XCTAssertEqual(left.width, DockGeometry.revealThickness)
        XCTAssertEqual(right.maxX, plainFrame.maxX)
        XCTAssertEqual(right.width, DockGeometry.revealThickness)

        // Full height: reveal answers to X alone, so the whole edge is live.
        XCTAssertEqual(left.height, plainFrame.height)
        XCTAssertEqual(left.minY, plainFrame.minY)
        XCTAssertEqual(right.height, plainFrame.height)
    }

    /// Only the bezel opens a side strip, so a click near a window's edge
    /// does not pull one out; the proximity band only sizes a shown strip.
    func testSideRevealIsTheBezelAndGrowthIsTheBand() {
        for edge: DockEdge in [.left, .right] {
            let zone = DockGeometry.revealZone(for: edge, screenFrame: plainFrame,
                                               menuBarHeight: 24, auxLeft: nil, auxRight: nil)
            let atBezel = edge == .left ? plainFrame.minX + 1 : plainFrame.maxX - 1
            XCTAssertTrue(zone.contains(NSPoint(x: atBezel, y: plainFrame.midY)))
            for distance: CGFloat in [35, 70, 139] {
                let x = edge == .left ? plainFrame.minX + distance : plainFrame.maxX - distance
                XCTAssertFalse(zone.contains(NSPoint(x: x, y: plainFrame.midY)))
                let proximity = DockGeometry.proximity(pointerX: x, edge: edge, screenFrame: plainFrame)
                XCTAssertEqual(proximity, 1 - distance / DockGeometry.proximityRange, accuracy: 0.001)
                XCTAssertGreaterThan(DockGeometry.stripBreadth(proximity: proximity), DockGeometry.stripMinBreadth)
            }
            let outside = edge == .left ? plainFrame.minX + 141 : plainFrame.maxX - 141
            XCTAssertFalse(zone.contains(NSPoint(x: outside, y: plainFrame.midY)))
        }
    }

    // MARK: - Which screen

    /// The arrangement the right edge failed on
    /// (`docs/qa/reports/2026-09-16-tester2.md`): the 1728x1117 built-in
    /// display with the menu bar, and a 1920x1080 external stacked directly
    /// above it. The pointer at the external's right bezel is inside no
    /// reveal zone of the built-in's — which is what `NSScreen.main` names for
    /// an app with no key window — and inside the external's right zone. The
    /// dock has to ask the screen under the pointer, which is what
    /// `EdgeDockController.pointerMoved` does through
    /// `DockGeometry.screen(under:)`.
    func testARightBezelOnASecondDisplayIsInThatDisplaysZoneAndNoneOfTheMainScreens() {
        let builtIn = NSRect(x: 0, y: 0, width: 1728, height: 1117)
        let external = NSRect(x: 0, y: 1117, width: 1920, height: 1080)
        // Where tester2 clicked: the last column of the external, mid-height.
        let pointer = NSPoint(x: 1919, y: 1650)

        XCTAssertFalse(builtIn.contains(pointer))
        XCTAssertTrue(external.contains(pointer))
        for edge in DockEdge.allCases {
            let zone = DockGeometry.revealZone(
                for: edge, screenFrame: builtIn, menuBarHeight: 33, auxLeft: nil, auxRight: nil
            )
            XCTAssertFalse(zone.contains(pointer), "the built-in's \(edge) zone answered for another display")
        }
        let zone = DockGeometry.revealZone(
            for: .right, screenFrame: external, menuBarHeight: 30, auxLeft: nil, auxRight: nil
        )
        XCTAssertTrue(zone.contains(pointer))

        // Half-open: the seam between the two belongs to the upper display, so
        // a pointer there is on exactly one screen.
        let seam = NSPoint(x: 100, y: 1117)
        XCTAssertFalse(builtIn.contains(seam))
        XCTAssertTrue(external.contains(seam))
    }

    func testProximityIgnoresYAndFallsOffWithDistance() {
        XCTAssertEqual(
            DockGeometry.proximity(pointerX: plainFrame.maxX, edge: .right, screenFrame: plainFrame),
            1, accuracy: 0.001
        )
        XCTAssertEqual(
            DockGeometry.proximity(pointerX: plainFrame.minX, edge: .left, screenFrame: plainFrame),
            1, accuracy: 0.001
        )
        let half = DockGeometry.proximity(
            pointerX: plainFrame.maxX - DockGeometry.proximityRange / 2,
            edge: .right,
            screenFrame: plainFrame
        )
        XCTAssertEqual(half, 0.5, accuracy: 0.001)
        XCTAssertEqual(
            DockGeometry.proximity(pointerX: plainFrame.midX, edge: .right, screenFrame: plainFrame),
            0, accuracy: 0.001, "past the range there is no pull at all"
        )
    }

    func testStripBreadthGrowsWithCloseness() {
        XCTAssertEqual(DockGeometry.stripBreadth(proximity: 0), DockGeometry.stripMinBreadth)
        XCTAssertEqual(DockGeometry.stripBreadth(proximity: 1), DockGeometry.stripMaxBreadth)
        // Clamped, so a pointer past the bezel does not widen it further.
        XCTAssertEqual(DockGeometry.stripBreadth(proximity: 3), DockGeometry.stripMaxBreadth)
    }

    /// A tab grows across the strip to hold its label, and
    /// the strip with its widest tab; along the top the tabs add up.
    func testAWideTabThickensASideStripAndLengthensTheTopOne() {
        XCTAssertEqual(DockGeometry.stripBreadth(proximity: 1, tabBreadth: 68), 68 + DockGeometry.stripPadding)
        XCTAssertEqual(DockGeometry.stripBreadth(proximity: 0, tabBreadth: 68), DockGeometry.stripMinBreadth, "peeks the same at rest")
        XCTAssertEqual(DockGeometry.stripLength(tabBreadths: [34, 68], edge: .top), 34 + 68 + DockGeometry.tabSpacing + DockGeometry.inverseCornerRadius * 2)
        XCTAssertEqual(DockGeometry.stripLength(tabBreadths: [34, 68], edge: .right), DockGeometry.stripLength(tabCount: 2, edge: .right), "a side tab's height never changes")
        XCTAssertEqual(DockGeometry.stripLength(tabBreadths: [], edge: .top), DockGeometry.stripLength(tabCount: 1, edge: .top))
        let side = DockGeometry.stripFrame(for: .right, tabBreadths: [34, 68], screenFrame: plainFrame, menuBarHeight: 24, auxLeft: nil, auxRight: nil)
        XCTAssertEqual(side.width, 68 + DockGeometry.stripPadding)
        XCTAssertEqual(side.maxX, plainFrame.maxX)
        let plain = DockGeometry.stripFrame(for: .right, tabCount: 2, screenFrame: plainFrame, menuBarHeight: 24, auxLeft: nil, auxRight: nil)
        XCTAssertEqual(side.height, plain.height)
        let top = DockGeometry.stripFrame(for: .top, tabBreadths: [34, 68], screenFrame: notchedFrame, menuBarHeight: 24, auxLeft: nil, auxRight: nil)
        let plainTop = DockGeometry.stripFrame(for: .top, tabCount: 2, screenFrame: notchedFrame, menuBarHeight: 24, auxLeft: nil, auxRight: nil)
        XCTAssertEqual(top.height, plainTop.height, "a badge sits under the icon inside the tab's height")
        XCTAssertEqual(top.width, plainTop.width + 34)
        XCTAssertEqual(top.midX, plainTop.midX, accuracy: 0.001, "still centred on the notch")
    }

    func testOffscreenFrameSitsFullyPastItsOwnBezel() {
        let frame = NSRect(x: 2180, y: 400, width: 380, height: 520)
        let right = DockGeometry.offscreenFrame(frame, for: .right)
        XCTAssertEqual(right.minX, frame.maxX, "starts where the panel ends, i.e. off-screen")

        let left = DockGeometry.offscreenFrame(NSRect(x: 0, y: 400, width: 380, height: 520), for: .left)
        XCTAssertEqual(left.maxX, 0)

        let top = DockGeometry.offscreenFrame(
            NSRect(x: 400, y: 908, width: 620, height: 300), for: .top
        )
        XCTAssertEqual(top.minY, 1208)
    }

    func testSideSurfaceMovesDownWithoutMovingToolbar() {
        let screen = NSRect(x: 0, y: 0, width: 1728, height: 1117)
        let visible = NSRect(x: 0, y: 30, width: 1728, height: 1060)
        for edge in [DockEdge.left, .right] {
            let frame = DockGeometry.sideExpandedFrame(edge: edge,
                contentSize: NSSize(width: 520, height: 520), tabCount: 3,
                screenFrame: screen, visibleFrame: visible)
            let railTop = frame.maxY - DockGeometry.contentInsets(for: edge).top
            XCTAssertEqual(railTop - DockGeometry.stripLength(tabCount: 3, edge: edge) / 2, screen.midY)
            XCTAssertGreaterThanOrEqual(frame.minY, visible.minY)
            XCTAssertLessThanOrEqual(frame.maxY, visible.maxY)
            XCTAssertEqual(frame.height, 520)
        }
    }

    func testSideTabsAreSquareAndTopKeepsItsSize() {
        XCTAssertEqual(DockGeometry.tabExtent(for: .right), DockGeometry.sideTabWidth)
        XCTAssertEqual(DockGeometry.tabExtent(for: .top), DockGeometry.tabSize)
    }

    // MARK: - Strip

    func testSideStripGrowsWithTabCountAndStaysCentred() {
        let one = DockGeometry.stripFrame(
            for: .right, tabCount: 1, screenFrame: plainFrame,
            menuBarHeight: 24, auxLeft: nil, auxRight: nil
        )
        let three = DockGeometry.stripFrame(
            for: .right, tabCount: 3, screenFrame: plainFrame,
            menuBarHeight: 24, auxLeft: nil, auxRight: nil
        )

        XCTAssertEqual(one.maxX, plainFrame.maxX)
        XCTAssertEqual(three.maxX, plainFrame.maxX)
        XCTAssertEqual(one.midY, plainFrame.midY)
        XCTAssertEqual(three.midY, plainFrame.midY)
        XCTAssertGreaterThan(three.height, one.height)
        XCTAssertEqual(
            three.height - one.height,
            2 * (DockGeometry.sideTabHeight + DockGeometry.tabSpacing),
            accuracy: 0.01
        )
    }

    func testTopStripIsHorizontalUnderTheNotch() {
        let strip = DockGeometry.stripFrame(
            for: .top, tabCount: 3, screenFrame: notchedFrame,
            menuBarHeight: 74, auxLeft: notchedAuxLeft, auxRight: notchedAuxRight
        )
        let notch = DockGeometry.notchRect(
            screenFrame: notchedFrame, menuBarHeight: 74,
            auxLeft: notchedAuxLeft, auxRight: notchedAuxRight
        )

        XCTAssertGreaterThan(strip.width, strip.height)
        XCTAssertEqual(strip.midX, notch.midX, accuracy: 0.01)
        XCTAssertEqual(strip.maxY, notch.minY - DockGeometry.topStripGap, accuracy: 0.01, "preserves the gap below the notch")
    }

    // MARK: - Shape

    /// The side paths are the top path rotated, and a wrong transform shows up
    /// as a shape that no longer fills its bounds.
    func testPanelPathFillsItsBoundsOnEveryEdge() {
        let bounds = CGRect(x: 0, y: 0, width: 380, height: 520)
        for edge in DockEdge.allCases {
            let box = DockGeometry.panelPath(for: edge, in: bounds).boundingBoxOfPath
            XCTAssertEqual(box.minX, bounds.minX, accuracy: 0.5, "\(edge) minX")
            XCTAssertEqual(box.minY, bounds.minY, accuracy: 0.5, "\(edge) minY")
            XCTAssertEqual(box.maxX, bounds.maxX, accuracy: 0.5, "\(edge) maxX")
            XCTAssertEqual(box.maxY, bounds.maxY, accuracy: 0.5, "\(edge) maxY")
        }
    }

    /// The flare pulls the body in, so a point just inside the bezel corner is
    /// outside the shape while the same point further along the edge is inside.
    func testTopFlareCarvesTheCornersAndKeepsTheBezelEdge() {
        let bounds = CGRect(x: 0, y: 0, width: 380, height: 520)
        let path = DockGeometry.panelPath(for: .top, in: bounds)

        XCTAssertFalse(
            path.contains(CGPoint(x: 2, y: 500)),
            "the top-left corner is carved out by the concave arc"
        )
        XCTAssertTrue(
            path.contains(CGPoint(x: 190, y: 519)),
            "the bezel edge itself still runs the full width"
        )
        XCTAssertTrue(
            path.contains(CGPoint(x: 190, y: 260)),
            "the body is untouched"
        )
    }

    func testTabStripLengthClearsTheFlareAtBothEnds() {
        XCTAssertEqual(
            DockGeometry.stripLength(tabCount: 1, edge: .top),
            DockGeometry.tabSize + DockGeometry.inverseCornerRadius * 2
        )
        XCTAssertEqual(
            DockGeometry.stripLength(tabCount: 1, edge: .right),
            DockGeometry.sideTabHeight + DockGeometry.toolbarInset * 2
        )
    }

    // MARK: - Expanded

    func testExpandedPanelHugsItsEdge() {
        let size = NSSize(width: 380, height: 520)
        let right = DockGeometry.expandedFrame(
            for: .right, contentSize: size, screenFrame: plainFrame,
            visibleFrame: plainFrame.insetBy(dx: 0, dy: 24),
            menuBarHeight: 24, auxLeft: nil, auxRight: nil
        )

        XCTAssertEqual(right.maxX, plainFrame.maxX)
        XCTAssertEqual(right.width, 380)
        XCTAssertEqual(right.height, 520)
    }

    func testExpandedPanelIsClampedToWhatIsVisible() {
        let visible = NSRect(x: 0, y: 24, width: 2560, height: 1392)
        let tall = DockGeometry.expandedFrame(
            for: .right, contentSize: NSSize(width: 380, height: 9000),
            screenFrame: plainFrame, visibleFrame: visible,
            menuBarHeight: 24, auxLeft: nil, auxRight: nil
        )

        XCTAssertLessThanOrEqual(tall.height, visible.height)
        XCTAssertGreaterThanOrEqual(tall.minY, visible.minY)
        XCTAssertLessThanOrEqual(tall.maxY, visible.maxY)
    }

    func testTopExpandedPanelHangsFromTheNotch() {
        let panel = DockGeometry.expandedFrame(
            for: .top, contentSize: NSSize(width: 620, height: 260),
            screenFrame: notchedFrame,
            visibleFrame: NSRect(x: 0, y: 0, width: 1512, height: 908),
            menuBarHeight: 74, auxLeft: notchedAuxLeft, auxRight: notchedAuxRight
        )
        let notch = DockGeometry.notchRect(
            screenFrame: notchedFrame, menuBarHeight: 74,
            auxLeft: notchedAuxLeft, auxRight: notchedAuxRight
        )

        XCTAssertEqual(panel.midX, notch.midX, accuracy: 0.01)
        XCTAssertEqual(panel.maxY, notchedFrame.maxY - 74 - DockGeometry.topStripGap, accuracy: 0.01,
                       "hangs under the menu bar and the notch, clear of the housing")
        XCTAssertEqual(panel.width, 620)
    }
}
