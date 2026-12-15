import AppKit

/// Where a dock's window goes, and when the pointer is close enough to open it.
///
/// Every function comes in two shapes: one taking plain rects, one taking an
/// `NSScreen`. The rect versions hold all the logic, because an `NSScreen`
/// cannot be constructed in a test and this is exactly the code that needs
/// pinning down — a notch is 200pt of screen that only exists on some Macs.
enum DockGeometry {
    /// The fake notch drawn on Macs without a camera housing. Roughly the size
    /// of a real one, so the top dock looks deliberate rather than arbitrary.
    static let virtualNotchWidth: CGFloat = 200
    /// How close to a side edge the pointer must come before that dock
    /// reveals. The bezel itself, not a band: a click near the edge of a
    /// window must not pull a strip out. Once shown, the strip stays and
    /// tracks the pointer across all of `proximityRange`.
    static let revealThickness: CGFloat = 2
    static let tabSize: CGFloat = 34
    /// Side buttons are square, with a larger glyph and a tight active plate.
    static let sideTabHeight: CGFloat = 40
    static let sideTabWidth: CGFloat = 40
    static let toolbarInset: CGFloat = 9
    static let toolbarFlare: CGFloat = 6
    static let toolbarCornerRadius: CGFloat = 10
    static let tabSpacing: CGFloat = 6
    static let stripPadding: CGFloat = 6
    static let panelCornerRadius: CGFloat = 18

    /// How far a side strip peeks out at its thinnest and its widest. It grows
    /// as the pointer closes in, so the tab meets the pointer rather than
    /// sitting at one size waiting to be hit.
    /// The peek: a sliver with no artwork, shown while the pointer is near
    /// but has not reached the bezel, so the edge says something is there.
    static let stripMinBreadth: CGFloat = 6
    /// How near a side edge the pointer must come for the peek.
    static let peekDistance: CGFloat = 40
    static var stripMaxBreadth: CGFloat { tabSize + stripPadding }
    /// Distance from the bezel at which a strip is at its thinnest.
    static let proximityRange: CGFloat = 140
    /// The concave flare where a dock meets the bezel.
    static let inverseCornerRadius: CGFloat = 12
    /// Gap between the notch's bottom edge and a strip hanging below it.
    static let topStripGap: CGFloat = 8
    /// The top panel's tool switcher: a column inside its glass, on the
    /// leading side, and the square button each tool gets in it.
    static let topTabSize: CGFloat = 32
    static let topTabSpacing: CGFloat = 4
    /// The top's switcher buttons sit as far off the glass as the page's cards do, on every side,
    /// so their corners are concentric with the panel's (radius less the gap) and match the cards'.
    static let topTabInset: CGFloat = 12
    static let topTabRadius: CGFloat = floatCornerRadius - topTabInset
    static let topRailWidth: CGFloat = topTabSize + 2 * topTabInset
    /// The leading corners of the darker area the page sits on beside the switcher: the kit's smallest surface
    /// corner, the 8px a page's own `.rail` gives the same area (DESIGN.md 19, Vadim 2026-12-15).
    static let paneCornerRadius: CGFloat = 8
    /// How tall a top panel is for a gizmo that names no height for the top:
    /// one whose own `place` is a side, put on the top by `layout.json`.
    static let topDefaultHeight: CGFloat = 320

    // MARK: - Screens

    /// The screen the pointer is on, out of every one attached. A dock answers
    /// to this screen's edges and no other's: the bezel the pointer has reached
    /// is on the display under it, not on whichever display `NSScreen.main`
    /// names. That is the screen with the key window, or the menu-bar screen
    /// when there is none, which for a menu-bar app is nearly always — so the
    /// docks used to live on the built-in display whatever the pointer did,
    /// and a pointer at the right bezel of an external display never entered
    /// a reveal zone at all.
    ///
    /// `nil` between displays, or for the instant after one is unplugged.
    /// `NSRect.contains` is half-open, so a pointer on the seam between two
    /// adjoining displays belongs to exactly one of them.
    static func screen(under point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    // MARK: - Notch

    static func notchRect(
        screenFrame: NSRect,
        menuBarHeight: CGFloat,
        auxLeft: NSRect?,
        auxRight: NSRect?
    ) -> NSRect {
        let height = max(menuBarHeight, 1)
        if let auxLeft, let auxRight {
            let width = auxRight.minX - auxLeft.maxX
            // A non-positive gap means the two areas met or overlapped, which
            // is not a housing. Fall through to the virtual notch rather than
            // hand back an inverted rect that every later frame inherits.
            if width > 0 {
                return NSRect(
                    x: auxLeft.maxX,
                    y: screenFrame.maxY - height,
                    width: width,
                    height: height
                )
            }
        }
        return NSRect(
            x: screenFrame.midX - virtualNotchWidth / 2,
            y: screenFrame.maxY - height,
            width: virtualNotchWidth,
            height: height
        )
    }

    static func notchRect(on screen: NSScreen) -> NSRect {
        notchRect(
            screenFrame: screen.frame,
            menuBarHeight: menuBarHeight(of: screen),
            auxLeft: screen.auxiliaryTopLeftArea,
            auxRight: screen.auxiliaryTopRightArea
        )
    }

    /// `visibleFrame` excludes the menu bar, so the difference at the top is
    /// its height — and on a notched Mac that is the housing's height too.
    static func menuBarHeight(of screen: NSScreen) -> CGFloat {
        max(screen.frame.maxY - screen.visibleFrame.maxY, 1)
    }

    // MARK: - Reveal zones

    static func revealZone(
        for edge: DockEdge,
        screenFrame: NSRect,
        menuBarHeight: CGFloat,
        auxLeft: NSRect?,
        auxRight: NSRect?
    ) -> NSRect {
        switch edge {
        case .top:
            let notch = notchRect(
                screenFrame: screenFrame,
                menuBarHeight: menuBarHeight,
                auxLeft: auxLeft,
                auxRight: auxRight
            )
            // The notch itself plus a hair below it: a wider band opened
            // the shelf for a pointer only passing by the menu bar.
            return NSRect(x: notch.minX, y: notch.minY - 2,
                          width: notch.width, height: notch.height + 2)
        case .left, .right:
            // Full height: a side dock answers to how far along X the pointer
            // is and nothing else, so the whole edge is live rather than a band
            // in the middle you have to find.
            let x = edge == .left ? screenFrame.minX : screenFrame.maxX - revealThickness
            return NSRect(
                x: x,
                y: screenFrame.minY,
                width: revealThickness,
                height: screenFrame.height
            )
        }
    }

    // MARK: - Proximity

    /// 1 at the bezel, 0 at `proximityRange` away. Horizontal distance only —
    /// how far down the screen the pointer is says nothing about whether it is
    /// heading for a side dock.
    static func proximity(pointerX: CGFloat, edge: DockEdge, screenFrame: NSRect) -> CGFloat {
        let bezelX = edge == .left ? screenFrame.minX : screenFrame.maxX
        let distance = abs(pointerX - bezelX)
        guard distance < proximityRange else { return 0 }
        return 1 - distance / proximityRange
    }

    /// Thickness of a strip at a given closeness, for tabs `tabBreadth`
    /// across. Padded on one side only: the other faces the bezel, where the
    /// tab sits flush.
    static func stripBreadth(proximity: CGFloat, tabBreadth: CGFloat = tabSize) -> CGFloat {
        let clamped = min(max(proximity, 0), 1)
        return stripMinBreadth + (tabBreadth + stripPadding - stripMinBreadth) * clamped
    }

    /// Keep recognizable artwork at every width, scaling uniformly from 7pt
    /// in the compact strip to 15pt in the full strip.
    static func stripIconSize(availableWidth: CGFloat) -> CGFloat {
        let compactWidth: CGFloat = 8
        let progress = min(max((availableWidth - compactWidth) / (sideTabWidth - compactWidth), 0), 1)
        return min(max(availableWidth, 0), 7 + 8 * progress)
    }

    /// Where a panel starts its slide in: pushed fully past its own bezel, so it
    /// arrives from off-screen rather than fading in on top of the desktop.
    static func offscreenFrame(_ frame: NSRect, for edge: DockEdge) -> NSRect {
        switch edge {
        case .top: return frame.offsetBy(dx: 0, dy: frame.height)
        case .left: return frame.offsetBy(dx: -frame.width, dy: 0)
        case .right: return frame.offsetBy(dx: frame.width, dy: 0)
        }
    }

    static func revealZone(_ edge: DockEdge, on screen: NSScreen) -> NSRect {
        revealZone(
            for: edge,
            screenFrame: screen.frame,
            menuBarHeight: menuBarHeight(of: screen),
            auxLeft: screen.auxiliaryTopLeftArea,
            auxRight: screen.auxiliaryTopRightArea
        )
    }

    // MARK: - Strip

    /// Length of a strip holding `tabCount` tabs of the plain size, along its
    /// long axis. The ends clear `inverseCornerRadius` rather than
    /// `stripPadding`, because that is where the flare eats into the shape.
    static func stripLength(tabCount: Int, edge: DockEdge) -> CGFloat {
        stripLength(tabBreadths: Array(repeating: tabSize, count: tabCount), edge: edge)
    }

    /// Length of a strip holding one tab per breadth. Along the top the
    /// breadths are the tabs' widths and add up; down a side every tab is
    /// `sideTabHeight` tall whatever it holds, and the breadths set the
    /// strip's thickness instead (`stripFrame`).
    static func stripLength(tabBreadths: [CGFloat], edge: DockEdge) -> CGFloat {
        let count = CGFloat(max(tabBreadths.count, 1))
        let tabs = edge == .top ? max(tabBreadths.reduce(0, +), tabSize) : count * sideTabHeight
        return tabs + (count - 1) * tabSpacing + (edge == .top ? inverseCornerRadius : toolbarInset) * 2
    }

    /// How much of the long axis one tab takes. Side tabs are the tall ones.
    static func tabExtent(for edge: DockEdge) -> CGFloat {
        edge == .top ? tabSize : sideTabHeight
    }

    // MARK: - Shape

    /// The outline of a dock's glass: rounded outward on the three free sides,
    /// curved *inward* where it meets the bezel, so the panel reads as growing
    /// out of the screen edge rather than being laid on top of it.
    ///
    /// Built once for a top-facing dock and rotated, because getting one piece
    /// of concave geometry right is cheaper than getting three right.
    static func panelPath(for edge: DockEdge, in bounds: CGRect) -> CGPath {
        switch edge {
        case .top:
            return flaredTopPath(width: bounds.width, height: bounds.height)
        case .left:
            // (x, y) → (width - y, x): a quarter turn that lands the flared
            // side on the left.
            var turn = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: bounds.width, ty: 0)
            let path = flaredTopPath(width: bounds.height, height: bounds.width)
            return path.copy(using: &turn) ?? path
        case .right:
            // (x, y) → (y, height - x): the other quarter turn.
            var turn = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: bounds.height)
            let path = flaredTopPath(width: bounds.height, height: bounds.width)
            return path.copy(using: &turn) ?? path
        }
    }

    /// Toolbar keeps its own compact radius and padding; only the bezel flares.
    static func toolbarPath(for edge: DockEdge, in bounds: CGRect) -> CGPath {
        guard edge != .top else { return panelPath(for: edge, in: bounds) }
        let path = flaredTopPath(width: bounds.height, height: bounds.width,
                                innerRadius: toolbarCornerRadius, flareRadius: toolbarFlare)
        var transform = edge == .right
            ? CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: bounds.height)
            : CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: bounds.width, ty: 0)
        return path.copy(using: &transform) ?? path
    }

    /// A `w`×`h` box whose top edge runs the full width, whose sides pull in by
    /// `inverseCornerRadius` through a concave arc, and whose bottom corners are
    /// rounded the ordinary way.
    ///
    /// Layer coordinates, so y grows upward and `h` is the bezel side.
    private static func flaredTopPath(width w: CGFloat, height h: CGFloat,
                                      innerRadius: CGFloat = panelCornerRadius,
                                      flareRadius: CGFloat = inverseCornerRadius) -> CGPath {
        // Clamped so a small strip degrades into a plausible shape instead of
        // an inside-out one.
        let r = min(flareRadius, w / 3, h / 3)
        let R = min(innerRadius, (w - 2 * r) / 2, h / 2)

        let path = CGMutablePath()
        path.move(to: CGPoint(x: r, y: R))
        path.addArc(
            tangent1End: CGPoint(x: r, y: 0),
            tangent2End: CGPoint(x: r + R, y: 0),
            radius: R
        )
        path.addLine(to: CGPoint(x: w - r - R, y: 0))
        path.addArc(
            tangent1End: CGPoint(x: w - r, y: 0),
            tangent2End: CGPoint(x: w - r, y: R),
            radius: R
        )
        path.addLine(to: CGPoint(x: w - r, y: h - r))
        // Concave: the arc's centre sits outside the body, at the corner the
        // curve is flaring into.
        path.addArc(
            center: CGPoint(x: w, y: h - r),
            radius: r,
            startAngle: .pi,
            endAngle: .pi / 2,
            clockwise: true
        )
        path.addLine(to: CGPoint(x: 0, y: h))
        path.addArc(
            center: CGPoint(x: 0, y: h - r),
            radius: r,
            startAngle: .pi / 2,
            endAngle: 0,
            clockwise: true
        )
        path.closeSubpath()
        return path
    }

    /// The dock's own margin around a resident: none. Every resident is a gizmo
    /// page now, and the kit gives its body 12pt of padding, the same gutter a
    /// ring window has. While this was 14 a docked page sat 26pt off the glass
    /// and 12pt off it in a window, so one gizmo looked like two designs.
    static let contentMargin: CGFloat = 0

    /// A side panel, and the page inside it: the panel less the tab rail and
    /// its gap, and less the rail's flare at the top. `WebGizmo`'s default size
    /// is this, so `.gizmate/preview.png` is drawn at the size the panel shows.
    static let sidePanelSize = NSSize(width: 414, height: 520)
    static let sideContentSize = NSSize(width: sidePanelSize.width - sideTabWidth - stripPadding - 8,
                                        height: sidePanelSize.height - toolbarFlare)
    /// The top panel's page: 620 less the flare's clearance on each side.
    static let topPanelWidth: CGFloat = 620
    static let topContentWidth: CGFloat = topPanelWidth - 2 * inverseCornerRadius

    /// How far a dock's content must stay clear of the bezel side, so it never
    /// lands under a flare.
    static func contentInsets(for edge: DockEdge) -> NSEdgeInsets {
        let r = inverseCornerRadius
        switch edge {
        case .top: return NSEdgeInsets(top: 0, left: r, bottom: 0, right: r)
        case .left, .right: return NSEdgeInsets(top: r, left: 0, bottom: r, right: 0)
        }
    }

    static func stripFrame(
        for edge: DockEdge,
        tabCount: Int,
        proximity: CGFloat = 1,
        screenFrame: NSRect,
        menuBarHeight: CGFloat,
        auxLeft: NSRect?,
        auxRight: NSRect?
    ) -> NSRect {
        stripFrame(for: edge, tabBreadths: Array(repeating: tabSize, count: tabCount), proximity: proximity,
                   screenFrame: screenFrame, menuBarHeight: menuBarHeight, auxLeft: auxLeft, auxRight: auxRight)
    }

    /// The strip's window for one tab per breadth: a side strip is as thick
    /// as its widest tab, and the top strip as long as its tabs laid end to
    /// end; the top strip's thickness is the tab's, since a badge sits
    /// under the icon inside it.
    static func stripFrame(
        for edge: DockEdge,
        tabBreadths: [CGFloat],
        proximity: CGFloat = 1,
        screenFrame: NSRect,
        menuBarHeight: CGFloat,
        auxLeft: NSRect?,
        auxRight: NSRect?
    ) -> NSRect {
        let length = stripLength(tabBreadths: tabBreadths, edge: edge)
        let breadth = stripBreadth(proximity: proximity, tabBreadth: edge == .top ? tabSize : max(sideTabWidth, tabBreadths.max() ?? tabSize))
        switch edge {
        case .top:
            let notch = notchRect(
                screenFrame: screenFrame,
                menuBarHeight: menuBarHeight,
                auxLeft: auxLeft,
                auxRight: auxRight
            )
            return NSRect(
                x: notch.midX - length / 2,
                y: notch.minY - breadth - topStripGap,
                width: length,
                height: breadth
            )
        case .left, .right:
            let x = edge == .left ? screenFrame.minX : screenFrame.maxX - breadth
            return NSRect(
                x: x,
                y: screenFrame.midY - length / 2,
                width: breadth,
                height: length
            )
        }
    }

    static func stripFrame(
        _ edge: DockEdge,
        tabBreadths: [CGFloat],
        proximity: CGFloat = 1,
        on screen: NSScreen
    ) -> NSRect {
        stripFrame(
            for: edge,
            tabBreadths: tabBreadths,
            proximity: proximity,
            screenFrame: screen.frame,
            menuBarHeight: menuBarHeight(of: screen),
            auxLeft: screen.auxiliaryTopLeftArea,
            auxRight: screen.auxiliaryTopRightArea
        )
    }

    /// Keep the side toolbar at its peek position while content extends downward.
    static func sideExpandedFrame(edge: DockEdge, contentSize: NSSize, tabCount: Int,
                                  screenFrame: NSRect, visibleFrame: NSRect) -> NSRect {
        let width = min(contentSize.width, visibleFrame.width)
        let railTop = screenFrame.midY + stripLength(tabCount: tabCount, edge: edge) / 2
        let top = min(visibleFrame.maxY, railTop + contentInsets(for: edge).top)
        let height = min(contentSize.height, max(0, top - visibleFrame.minY))
        return NSRect(x: edge == .left ? screenFrame.minX : screenFrame.maxX - width,
                      y: top - height, width: width, height: height)
    }

    // MARK: - Floating (the Glass look)

    /// Off every screen edge: the bezel to the round buttons, and the visible
    /// frame's edges to a panel.
    static let floatInset: CGFloat = 10
    static let orbSize: CGFloat = 40
    static let orbSpacing: CGFloat = 10
    /// The round buttons to the panel they open.
    static let floatGap: CGFloat = 10
    /// The ring window's radius: a page's edge shapes are drawn concentric with it (`--window-radius`).
    static let floatCornerRadius: CGFloat = WebGizmoPanel.cornerRadius
    /// Drawing room around a floating window for the glass's own shadow.
    static let floatShadowMargin: CGFloat = 30
    /// The menu bar to the top panel.
    static let topFloatGap: CGFloat = 8

    static func orbColumnLength(count: Int) -> CGFloat {
        let n = CGFloat(max(count, 1))
        return n * orbSize + (n - 1) * orbSpacing
    }

    /// The round buttons down a side, centred on the screen, in screen coordinates.
    static func orbColumnFrame(edge: DockEdge, count: Int, screenFrame: NSRect, visibleFrame: NSRect) -> NSRect {
        let length = orbColumnLength(count: count)
        let x = edge == .left ? screenFrame.minX + floatInset : screenFrame.maxX - floatInset - orbSize
        var y = screenFrame.midY - length / 2
        y = min(max(y, visibleFrame.minY + floatInset), visibleFrame.maxY - floatInset - length)
        return NSRect(x: x, y: y, width: orbSize, height: length)
    }

    /// The panel the buttons open, beside them and centred on them, kept
    /// inside the visible frame.
    static func floatingPanelFrame(edge: DockEdge, column: NSRect, contentSize: NSSize, visibleFrame: NSRect) -> NSRect {
        let height = min(contentSize.height, visibleFrame.height - 2 * floatInset)
        var y = column.midY - height / 2
        y = min(max(y, visibleFrame.minY + floatInset), visibleFrame.maxY - floatInset - height)
        let x = edge == .left ? column.maxX + floatGap : column.minX - floatGap - contentSize.width
        return NSRect(x: x, y: y, width: contentSize.width, height: height)
    }

    /// The top panel, a rectangle under the menu bar, centred on the notch.
    static func floatingTopFrame(contentSize: NSSize, screenFrame: NSRect, notch: NSRect, menuBarHeight: CGFloat) -> NSRect {
        var x = notch.midX - contentSize.width / 2
        x = min(max(x, screenFrame.minX + floatInset), screenFrame.maxX - floatInset - contentSize.width)
        let top = screenFrame.maxY - menuBarHeight - topFloatGap
        return NSRect(x: x, y: top - contentSize.height, width: contentSize.width, height: contentSize.height)
    }

    // MARK: - Expanded

    static func expandedFrame(
        for edge: DockEdge,
        contentSize: NSSize,
        screenFrame: NSRect,
        visibleFrame: NSRect,
        menuBarHeight: CGFloat,
        auxLeft: NSRect?,
        auxRight: NSRect?
    ) -> NSRect {
        let width = min(contentSize.width, visibleFrame.width)
        let height = min(contentSize.height, visibleFrame.height)
        switch edge {
        case .top:
            let notch = notchRect(
                screenFrame: screenFrame,
                menuBarHeight: menuBarHeight,
                auxLeft: auxLeft,
                auxRight: auxRight
            )
            // Comes straight out of the top edge, sharing the notch's top, so it
            // reads as the notch growing; its content starts below the housing.
            var x = notch.midX - width / 2
            x = min(max(x, screenFrame.minX), screenFrame.maxX - width)
            return NSRect(x: x, y: screenFrame.maxY - height, width: width, height: height)
        case .left, .right:
            let x = edge == .left ? screenFrame.minX : screenFrame.maxX - width
            var y = screenFrame.midY - height / 2
            y = min(max(y, visibleFrame.minY), visibleFrame.maxY - height)
            return NSRect(x: x, y: y, width: width, height: height)
        }
    }

    static func expandedFrame(_ edge: DockEdge, contentSize: NSSize, on screen: NSScreen) -> NSRect {
        expandedFrame(
            for: edge,
            contentSize: contentSize,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            menuBarHeight: menuBarHeight(of: screen),
            auxLeft: screen.auxiliaryTopLeftArea,
            auxRight: screen.auxiliaryTopRightArea
        )
    }
}
