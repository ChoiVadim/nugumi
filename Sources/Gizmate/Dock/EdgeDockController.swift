import AppKit
import Combine
import SwiftUI
import WebKit

/// Panel that may hang off the screen edges and over the menu bar.
///
/// `constrainFrameRect` is overridden for the same reason `RadialMenuPanel`
/// overrides it: AppKit silently pulls windows out from under the menu bar and
/// back onto the screen, which is exactly where the top dock lives.
///
/// `canBecomeKey` for the same reason `KeyableLivePanel` needs it: the docked
/// notes view has a text field, and a `.nonactivatingPanel` will not take key
/// focus by default — it would reveal and then swallow every keystroke.
/// The dock panel's content view, whose one job is to keep whatever is inside
/// it exactly its own size.
///
/// Neither of the usual mechanisms does that here. An autoresizing mask drops
/// its deltas when an in-flight `animator().frame` animation is interrupted,
/// which a dock's is on every hover cycle — the reason `GlassHostView` heals its
/// own subviews the same way. Constraints against this view do not re-solve
/// either: nothing in a borderless panel's subtree triggers a layout pass when
/// the window is resized with `display: false`, which is how a dock arrives.
/// Measured, not guessed: the panel read 380x520 while the glass inside it sat
/// at 380x189 across four reveals, having been pinned once at the size it
/// happened to have when it was installed.
///
/// Setting the frame on every resize is self-healing — any later resize
/// restores exact geometry no matter what was missed.
final class DockContentView: NSView {
    // Native glass draws its shadow outside its own bounds. Reserve drawing
    // space without changing the visible dock's geometry.
    var shadowMargin: CGFloat = 0 {
        didSet { resizeSubviews(withOldSize: bounds.size) }
    }
    var dockBounds: NSRect {
        NSRect(x: shadowMargin, y: shadowMargin,
               width: max(0, bounds.width - 2 * shadowMargin),
               height: max(0, bounds.height - 2 * shadowMargin))
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        subviews.forEach { $0.frame = dockBounds }
    }
}

final class EdgeDockPanel: NSPanel {
    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        // A dock keeps taking clicks while something else in Gizmate runs
        // modally. AppKit otherwise hands mouse events to the modal window
        // alone, and a modal here can be a consent card for some other
        // gizmo's run, opened by an agent over MCP and centred on a display
        // nobody is looking at: every tab on every edge went dead for as long
        // as that card waited, which read as "the edge does not open"
        // (found in testing, 2026-09-16). What is
        // on an edge has nothing to do with that question, so it answers to
        // the pointer regardless — the case `worksWhenModal` exists for.
        worksWhenModal = true
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override var canBecomeKey: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        EditKeyEquivalent.perform(event, in: self) || super.performKeyEquivalent(with: event)
    }
}

/// One dock, on one edge.
///
/// Hidden means no window: the panel is `orderOut` until `DockHoverMonitor`
/// reports the pointer inside this edge's reveal zone.
@MainActor
final class EdgeDockController {
    /// `strip` is the tabs alone, `expanded` is tabs plus the active item.
    enum DockState: Equatable {
        case hidden
        case strip
        case expanded(itemID: String)
    }

    let edge: DockEdge

    private let store: DockStore
    private let panel: EdgeDockPanel
    private var glass: GlassHostView?
    private var state: DockState = .hidden
    private var pointerLeftTimer: Timer?
    private var dismissMonitors: [Any] = []
    private var railBreadth: NSLayoutConstraint?
    /// The closeness the strip was last sized for, so a badge change keeps
    /// the strip at the pointer's reach rather than snapping it fully out.
    private var stripProximity: CGFloat = 1

    /// How long the pointer must be away before the dock closes. Long enough to
    /// cross the gap between a strip and the panel it opens, short enough not
    /// to linger over someone's work.
    private static let pointerLeftGrace: TimeInterval = 0.4
    /// A bare strip has no gap to cross, so it goes as soon as the pointer
    /// turns away.
    private static let stripLeftGrace: TimeInterval = 0.12
    /// How far from the bezel a shown side strip still holds.
    private static let stripHoldDistance: CGFloat = 50

    /// The screen this dock is showing on. Chosen when it reveals — the screen
    /// the pointer is on, see `DockGeometry.screen(under:)` — and kept until
    /// it hides, so a pointer wandering to another display while a panel is
    /// open does not drag the frame along with it. `nil` while hidden: no
    /// window, no screen.
    ///
    /// This used to be `NSScreen.main`. That is the screen with Gizmate's key
    /// window, or the menu-bar screen when it has none, which is almost
    /// always: the reveal zones sat on the built-in display's edges whatever
    /// the pointer did, and jumped to another display whenever a Gizmate
    /// window took focus there. The right edge of an external display stacked
    /// above the built-in one could therefore never open, because the pointer
    /// at its bezel was being checked against the built-in's frame.
    private var activeScreen: NSScreen?

    /// Where a dock should appear when something other than the pointer
    /// reaching a bezel opens it — a shortcut, a result routed to this edge:
    /// the screen the pointer is on, because that is where the person is
    /// looking. A dock already showing keeps the screen it is on.
    private func revealScreen() -> NSScreen? {
        if state != .hidden, let activeScreen { return activeScreen }
        return store.displays.screen ?? DockGeometry.screen(under: NSEvent.mouseLocation) ?? NSScreen.main
    }

    /// The top panel's own top strip, behind the menu bar and the notch: the
    /// panel starts at the screen's top edge so it comes out of it, and what it
    /// shows starts below the housing, where it can be seen.
    private var topContentInset: CGFloat {
        guard edge == .top, !floating, let screen = activeScreen else { return 0 }
        return DockGeometry.menuBarHeight(of: screen)
    }

    /// The tool the top panel showed last: hovering the top opens it again.
    private var lastTopItemID: String?

    /// The look this dock was revealed in (`DockStore.style`), kept until it
    /// hides so a change made while it is open does not rebuild half of it.
    private var look: DockStyle = .glass
    /// The Glass look: round buttons and rectangles held off the edges.
    private var floating: Bool { look == .glass }

    init(edge: DockEdge, store: DockStore) {
        self.edge = edge
        self.store = store
        panel = EdgeDockPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 520),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = DockContentView()
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Both surfaces use the same dark material, independent of the frontmost app.
        panel.appearance = NSAppearance(named: .darkAqua)
        // No shadow: macOS pairs a window shadow with a thin light rim, and on a
        // panel that hugs the bezel that rim reads as a border drawn along the
        // screen edge. The concave flare is what separates the dock from the
        // desktop; it does not need a second cue.
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        observeMenuTracking()
    }

    /// A context menu is its own window, so the pointer moving onto the menu a
    /// card just opened reads as the pointer leaving the panel — and a peek
    /// would close underneath the menu the user is still choosing from. Any
    /// menu counts, not just a card's: while one is tracking, the pointer is
    /// not saying anything about this dock.
    private func observeMenuTracking() {
        let center = NotificationCenter.default
        for (name, tracking) in [
            (NSMenu.didBeginTrackingNotification, true),
            (NSMenu.didEndTrackingNotification, false),
        ] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.menuIsTracking = tracking }
            }
        }
    }

    /// An open side dock is a window the user asked for, so it stays until they
    /// say otherwise: its tab clicked again, or Escape. Only the tab strip
    /// still comes and goes with the pointer, and the notch keeps its old
    /// hover-in, hover-out behaviour: it is a peek, not a window.
    private var staysOpen: Bool {
        guard case .expanded(let itemID) = state else { return false }
        return isPinned(itemID)
    }

    /// The user's choice for the tool currently open. Separate from
    /// `staysOpen` because the tab strip is a peek whatever this says.
    private func isPinned(_ itemID: String) -> Bool {
        store.dismissal(of: itemID, on: edge) == .pinned
    }

    /// Placement changed. An edge with nothing left on it must not reveal.
    func rebuild() {
        // Also a display it may no longer be on (Displays on the Edges page).
        guard dockItems().isEmpty || (state != .hidden && look != store.style)
            || activeScreen.map({ !store.displays.allows($0) }) == true else { return }
        transition(to: .hidden)
    }

    // MARK: - Hover

    private var debugPresenting = false

    func pointerMoved(to point: NSPoint) {
        guard !debugPresenting else { return }
        let shadowMargin = (panel.contentView as? DockContentView)?.shadowMargin ?? 0
        // The extra drawing space is not an interactive part of the dock.
        panel.ignoresMouseEvents = shadowMargin > 0
            && !panel.frame.insetBy(dx: shadowMargin, dy: shadowMargin).contains(point)
        // A menu is open somewhere — see `observeMenuTracking`.
        guard !menuIsTracking else { return }
        if state == .hidden {
            // The zone is on the screen the pointer is on — see `activeScreen`
            // for why it is not `NSScreen.main`'s.
            guard let screen = DockGeometry.screen(under: point), store.displays.allows(screen) else { return }
            let atBezel = DockGeometry.revealZone(edge, on: screen).contains(point)
            // A side edge peeks from a little way off; only the bezel opens it.
            // The Glass look has no sliver to peek with: its buttons come at the bezel.
            guard atBezel || (edge != .top && store.style == .black && screen.frame.contains(point)
                && Self.distanceToBezel(point, edge: edge, on: screen) < DockGeometry.peekDistance)
            else { return }
            let items = dockItems()
            guard !items.isEmpty else { return }
            activeScreen = screen
            // The notch is a handle you can already see, so hovering it can
            // commit. The side edges show nothing until you get there, so their
            // hover has to produce the affordance first — otherwise crossing
            // the screen opens a panel.
            let proximity: CGFloat? = edge == .top ? nil : (atBezel ? 1 : 0)
            let topItem = items.first { $0.id == lastTopItemID } ?? items[0]
            transition(to: edge == .top ? .expanded(itemID: topItem.id) : .strip,
                       initialProximity: proximity)
            return
        }

        guard let screen = activeScreen else { return }
        // A revealed side strip tracks the pointer: the closer it gets to the
        // bezel, the further the tab comes out to meet it. Horizontal distance
        // only — how far down the screen the pointer is says nothing about
        // whether it is heading for this edge.
        if state == .strip, edge != .top, !floating {
            resizeStrip(items: dockItems(), atBezel: DockGeometry.revealZone(edge, on: screen).contains(point), on: screen)
        }

        if pointerIsOverDock(point) {
            // Back over the dock — cancel any pending close.
            pointerLeftTimer?.invalidate()
            pointerLeftTimer = nil
            return
        }

        guard !staysOpen else { return }
        schedulePointerLeftClose()
    }

    /// Set directly rather than animated: the pointer's own motion is the
    /// animation, and a 0.1s easing on top of a 30Hz stream would lag behind it.
    private func resizeStrip(items: [DockItem], atBezel: Bool, on screen: NSScreen) {
        // Two sizes: the peek, and all the way out once the pointer reaches
        // the bezel. Out stays out: a strip that shrank as the pointer backed
        // off to aim at a button would move the button out from under it.
        let nearness: CGFloat = atBezel ? 1 : stripProximity
        // Once per change, not per pointer event: the window's frame reads
        // mid-flight while it animates, and re-aiming each tick restarts it.
        guard nearness != stripProximity else { return }
        stripProximity = nearness
        let frame = DockGeometry.stripFrame(
            edge,
            tabBreadths: items.map(\.tabBreadth),
            proximity: nearness,
            on: screen
        )
        // Out of the bezel the way `present` arrives: fast, then settling.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 0.9, 0.24, 1)
            panel.animator().setFrame(frame, display: true)
        }
    }

    /// How thick the rail beside an open resident is: the top rail hangs
    /// under the notch at the tab's height, a side rail is as wide as its
    /// widest tab.
    private static func railBreadth(edge: DockEdge, items: [DockItem]) -> CGFloat {
        edge == .top ? DockGeometry.stripMaxBreadth : max(DockGeometry.sideTabWidth, items.map(\.tabBreadth).max() ?? DockGeometry.tabSize) + DockGeometry.stripPadding
    }

    private static func distanceToBezel(_ point: NSPoint, edge: DockEdge, on screen: NSScreen) -> CGFloat {
        abs(point.x - (edge == .left ? screen.frame.minX : screen.frame.maxX))
    }

    private func pointerIsOverDock(_ point: NSPoint) -> Bool {
        let margin = (panel.contentView as? DockContentView)?.shadowMargin ?? 0
        if panel.frame.insetBy(dx: margin - 12, dy: margin - 12).contains(point) { return true }
        // Keep the trigger live while the opening animation moves the window.
        if let screen = activeScreen, edge == .top || state == .strip {
            guard screen.frame.contains(point) else { return false }
            // A shown side strip holds close to the bezel only; only
            // reaching the bezel opens it.
            return edge == .top
                ? DockGeometry.revealZone(edge, on: screen).contains(point)
                : Self.distanceToBezel(point, edge: edge, on: screen)
                    < (floating ? DockGeometry.floatInset + DockGeometry.orbSize + 24 : Self.stripHoldDistance)
        }
        return false
    }

    private func schedulePointerLeftClose() {
        guard pointerLeftTimer == nil else { return }
        let timer = Timer(timeInterval: state == .strip ? Self.stripLeftGrace : Self.pointerLeftGrace, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in self?.closeIfPointerStillAway() }
        }
        // `.common` rather than the default mode: a scroll or a menu tracking
        // loop would otherwise stall the timer and strand the dock open.
        RunLoop.main.add(timer, forMode: .common)
        pointerLeftTimer = timer
    }

    /// Never closes out from under someone typing. While the panel holds key
    /// focus in a text field the pointer is parked elsewhere by definition, and
    /// closing would throw away what was written.
    private func closeIfPointerStillAway() {
        pointerLeftTimer = nil
        guard state != .hidden, !staysOpen, !pointerIsOverDock(NSEvent.mouseLocation) else { return }
        if panel.isKeyWindow, panel.firstResponder is NSTextView { return }
        // A question this dock asked is still on screen (Rename… is one). The
        // pointer is on the alert by definition, and a shelf that closes
        // under the dialog about one of its files is answering nothing.
        if NSApp.modalWindow != nil, Self.waitsForModal(in: state) { return }
        transition(to: .hidden)
    }

    /// Whether a dock in `state` may have asked a question of its own, and so
    /// waits while a modal runs rather than closing under it. Only an expanded
    /// dock asks (Rename… comes from an open folder hub); a strip is a peek
    /// and has nothing to wait for. Before this the strip waited on *any*
    /// modal, and a consent card for some other gizmo's run left a 14pt sliver
    /// on the bezel that neither opened nor went away (tester2, round 2).
    static func waitsForModal(in state: DockState) -> Bool {
        if case .expanded = state { return true }
        return false
    }

    /// Whether any menu is on screen right now — see `observeMenuTracking`.
    private var menuIsTracking = false

    // MARK: - States

    private func dockItems() -> [DockItem] {
        WebGizmos.shared.dockItems(on: edge)
    }

    /// Puts the panel away now, with no fade, when it shows `itemID`: the tool
    /// on it is about to take a picture of the screen, or to open a window of
    /// its own, and a panel fading out would be in the picture.
    func dismiss(itemID: String) -> Bool {
        guard state == .expanded(itemID: itemID) else { return false }
        transition(to: .hidden)
        finishHiding()
        return true
    }

    /// Opens this dock straight onto one of its residents and hands it the
    /// keyboard, for a shortcut rather than for the pointer arriving.
    ///
    /// Every other way in is a hover, which is why nothing needed this before:
    /// the pointer is already at the edge by the time the panel exists. Ask's
    /// shortcut is pressed with the pointer anywhere, and it has to leave the
    /// caret in the chat's composer, so both steps are explicit here.
    /// Nothing here pins the panel open: a side dock already stays open in
    /// `.expanded` (`staysOpen`), and on the notch what keeps it up is
    /// `closeIfPointerStillAway` refusing to close over a focused text field,
    /// which is exactly the state this leaves it in.
    @discardableResult
    func reveal(itemID: String) -> Bool {
        guard dockItems().contains(where: { $0.id == itemID }) else { return false }
        activeScreen = revealScreen()
        transition(to: .expanded(itemID: itemID))
        SelfActivationGuard.activate()
        panel.makeKeyAndOrderFront(nil)
        return true
    }

    /// Opens and closes this dock a few times, reporting every frame that is
    /// supposed to be full-bleed after each one.
    ///
    /// Gated behind `GIZMATE_DOCK_DEBUG` and driven from `startDocks`, so it
    /// needs no pointer: the shrink-on-every-reveal it exists to measure is a
    /// cumulative one, which is exactly the kind a person cannot report
    /// accurately ("it was fine, now it is small") and a screenshot cannot
    /// either. Four rounds of guessing at that symptom is what this replaces.
    func debugRevealCycle(times: Int) async {
        let environment = ProcessInfo.processInfo.environment
        if let selectedEdge = environment["GIZMATE_DOCK_DEBUG"],
           ["left", "right", "top"].contains(selectedEdge), selectedEdge != edge.rawValue { return }
        guard let item = dockItems().first else { return }
        debugPresenting = true
        defer { debugPresenting = false }
        // Optional dwell for visual inspection; the default keeps geometry checks fast.
        let dwell = min(30, max(0.6, Double(environment["GIZMATE_DOCK_DEBUG_DWELL"] ?? "") ?? 0.6))
        func rect(_ r: NSRect) -> String {
            "\(Int(r.origin.x)),\(Int(r.origin.y)) \(Int(r.width))x\(Int(r.height))"
        }
        for round in 1...times {
            let revealStart = ProcessInfo.processInfo.systemUptime
            if edge != .top,
               let proximityText = environment["GIZMATE_DOCK_DEBUG_STRIP_PROXIMITY"],
               let proximity = Double(proximityText),
               let screen = environment["GIZMATE_DOCK_DEBUG_SCREEN"] == "builtin"
                   ? NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) : NSScreen.main {
                let distance = max((1 - min(max(proximity, 0.001), 1)) * DockGeometry.proximityRange, 1)
                let point = NSPoint(x: edge == .right ? screen.frame.maxX - distance : screen.frame.minX + distance,
                                    y: screen.frame.midY)
                debugPresenting = false
                pointerMoved(to: point)
                debugPresenting = true
                // Then press the first tab, the way a click opens it.
                if environment["GIZMATE_DOCK_DEBUG_OPEN"] == "1" {
                    // After the strip has finished arriving, as a person's click would be.
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    transition(to: .expanded(itemID: item.id))
                }
            } else if edge == .top, environment["GIZMATE_DOCK_DEBUG_SCREEN"] == "builtin",
               let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) {
                let zone = DockGeometry.revealZone(edge, on: screen)
                // Exercise the normal hover entry point on the actual notched
                // display, without moving the user's physical cursor.
                debugPresenting = false
                pointerMoved(to: NSPoint(x: zone.midX, y: zone.minY + 2))
                debugPresenting = true
            } else {
                reveal(itemID: item.id)
            }
            let revealMilliseconds = (ProcessInfo.processInfo.systemUptime - revealStart) * 1_000
            try? await Task.sleep(nanoseconds: UInt64(dwell * 1_000_000_000))
            NSLog(
                "[dock:\(edge)] #\(round) panel=\(rect(panel.frame)) "
                    + "revealMs=\(String(format: "%.1f", revealMilliseconds)) "
                    + "glass=\(rect(glass?.frame ?? .zero)) "
                    + "glassContent=\(rect(glass?.contentView.frame ?? .zero)) "
                    + "installed=\(rect(glass?.contentView.subviews.first?.frame ?? .zero)) "
                    + "state=\(state)"
            )
            transition(to: .hidden)
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    static func stateAfterTabClick(_ itemID: String, in state: DockState) -> DockState {
        state == .expanded(itemID: itemID) ? .strip : .expanded(itemID: itemID)
    }

    private weak var expandedSurface: NSView?
    /// The Glass look's round buttons on screen now, to fly back on close.
    private weak var orbColumn: NSView?
    /// The open dock's selection and page area, and the buttons it was built with: a switch among
    /// those same buttons changes only these two (DESIGN.md §12).
    private var selection = DockPick(nil)
    private weak var pageSlot: DockPageSlot?
    private var builtFaces: [Face] = []
    /// What a tool's button shows. A renamed or re-iconed tool is a rebuild, not a reuse.
    private struct Face: Equatable {
        let id: String, title: String, icon: RingIconKind
        static func of(_ items: [DockItem]) -> [Face] { items.map { Face(id: $0.id, title: $0.title, icon: $0.icon) } }
    }
    private var surfaceCloseGeneration = 0

    /// Files dropped on a tab: that tool opens and gets them as a drop on its page.
    private func deliver(_ urls: [URL], to id: String) {
        guard let item = dockItems().first(where: { $0.id == id }) else { return }
        if case .expanded(let open) = state, open == id {} else { springOpen(id) }
        item.receiveFiles?(urls.map(\.path))
    }

    /// Buttons dragged into a new order: layout.json takes it, as when the Edges page's rail is
    /// reordered. The buttons on screen already stand that way, so nothing is rebuilt, and a switch
    /// to another tool keeps them (`builtFaces`).
    private func reorder(_ ids: [String]) {
        var layout = WebGizmos.shared.layout
        layout.setIDs(ids.map { String($0.dropFirst("web.".count)) }, on: edge)
        WebGizmos.shared.updateLayout(layout)
        if !builtFaces.isEmpty { builtFaces = Face.of(dockItems()) }
    }

    /// A tool opened by a file held over its button: the same switch a click makes.
    private func springOpen(_ id: String) {
        transition(to: .expanded(itemID: id))
    }

    private func transition(to next: DockState, surfaceDidClose: Bool = false, initialProximity: CGFloat? = nil) {
        if state == .hidden { look = store.style }
        // A floating top panel has no strip under the notch to fall back to.
        let next = edge == .top && floating && next == .strip ? .hidden : next
        guard next != state else { return }
        surfaceCloseGeneration += 1
        let generation = surfaceCloseGeneration
        if next == .strip, case .expanded = state,
           !surfaceDidClose, let surface = expandedSurface {
            // Keep the window and rail fixed while only the resident goes. A floating panel leaves by
            // its layer, as it does on close; Black's, flush beside its toolbar, fades in place.
            if floating {
                leave(surface)
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.leaveDuration) { [weak self] in
                    guard let self, self.surfaceCloseGeneration == generation else { return }
                    self.transition(to: .strip, surfaceDidClose: true)
                }
                return
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                surface.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.surfaceCloseGeneration == generation else { return }
                    self.transition(to: .strip, surfaceDidClose: true)
                }
            }
            return
        }
        pointerLeftTimer?.invalidate()
        pointerLeftTimer = nil
        let items = dockItems()
        // Nothing to show, nowhere to show it, or asked to hide: all three
        // end the same way.
        guard !items.isEmpty, next != .hidden, let screen = activeScreen else {
            if state != .hidden { fadeOut() }
            state = .hidden
            activeScreen = nil
            removeDismissMonitors()
            return
        }
        let wasVisible = state != .hidden

        switch next {
        case .hidden:
            pointerLeftTimer?.invalidate()
            pointerLeftTimer = nil
            fadeOut()
            removeDismissMonitors()
            railBreadth = nil
            state = .hidden
            activeScreen = nil

        case .strip where floating:
            let column = DockGeometry.orbColumnFrame(edge: edge, count: items.count,
                                                     screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
            let orbs = DockOrbs.column(items: items, selection: DockPick(nil),
                                       onSpring: { [weak self] id in self?.springOpen(id) },
                                       onFiles: { [weak self] id, urls in self?.deliver(urls, to: id) },
                                       onMove: { [weak self] in self?.reorder($0) }) { [weak self] id in
                self?.transition(to: .expanded(itemID: id))
            }
            install(view: orbs, isTabStrip: true)
            orbColumn = orbs
            let margin = DockGeometry.floatShadowMargin
            panel.setFrame(column.insetBy(dx: -margin, dy: -margin), display: true)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            if !wasVisible { DockOrbs.flyOut(orbs, from: edge) }
            state = .strip
            installDismissMonitors()

        case .strip:
            install(view: hostingView(
                DockTabStrip(
                    items: items,
                    selection: DockPick(nil),
                    edge: edge,
                    onMove: { [weak self] in self?.reorder($0) }
                ) { [weak self] id in
                    self?.transition(to: .expanded(itemID: id))
                },
                dropsOn: items,
                onSpring: { [weak self] id in self?.springOpen(id) }
            ), isTabStrip: true)
            stripProximity = initialProximity ?? 1
            let stripFrame = DockGeometry.stripFrame(edge, tabBreadths: items.map(\.tabBreadth),
                                                     proximity: stripProximity, on: screen)
            if surfaceDidClose {
                // The surface is gone: shrink the transparent window instantly.
                // Animating its frame would stretch and move the surviving rail.
                panel.setFrame(stripFrame, display: true)
            } else {
                present(frame: stripFrame, animateFrame: wasVisible)
            }
            state = .strip
            installDismissMonitors()

        case .expanded(let itemID):
            guard let item = items.first(where: { $0.id == itemID }) ?? items.first else { return }
            var switching = false
            if case .expanded = state { switching = wasVisible }
            if edge == .top { lastTopItemID = item.id }
            if switching, let slot = pageSlot, slot.window === panel, builtFaces == Face.of(items) {
                // One open tool for another: the glass and its buttons stay, the selection moves
                // on the click's frame, and only the page changes (DESIGN.md §12).
                selection.id = item.id
                // A collapse still taking the panel away (its button clicked again) is called back.
                if let surface = expandedSurface,
                   surface.alphaValue < 1 || surface.layer?.animation(forKey: "leaveFade") != nil {
                    comeBack(surface)
                }
                // The page first: the leaving one keeps its height before the panel takes the new one's
                // (under Reduce Motion `slideTop` sets the frame at once).
                slot.show(item.id, make: { self.residentBox(item) }, reused: { item.reshow?() })
                if edge == .top { slideTop(to: topFrame(for: item, items: items, on: screen)) }
                state = .expanded(itemID: item.id)
                installDismissMonitors()
                return
            }
            let frame: NSRect
            let view: NSView
            if edge == .top {
                frame = topFrame(for: item, items: items, on: screen)
                view = expandedView(items: items, active: item)
            } else if floating {
                // The buttons stay exactly where the strip had them; the panel sits beside them.
                let column = DockGeometry.orbColumnFrame(edge: edge, count: items.count,
                                                         screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
                let panelRect = DockGeometry.floatingPanelFrame(edge: edge, column: column,
                                                                contentSize: DockGeometry.sideContentSize,
                                                                visibleFrame: screen.visibleFrame)
                frame = column.union(panelRect)
                view = floatingSideView(items: items, active: item,
                                        column: column.offsetBy(dx: -frame.minX, dy: -frame.minY),
                                        panel: panelRect.offsetBy(dx: -frame.minX, dy: -frame.minY),
                                        flyOut: !wasVisible)
            } else {
                let size = NSSize(width: DockGeometry.sidePanelSize.width, height: DockGeometry.sidePanelSize.height + topContentInset)
                frame = DockGeometry.sideExpandedFrame(edge: edge, contentSize: size, tabCount: items.count,
                                                       screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
                view = expandedView(items: items, active: item)
            }
            install(view: view, separateSurfaces: true, holdPrevious: switching)
            if wasVisible, let surface = expandedSurface {
                // The rail is already on screen. Lay out the new window in its
                // final position immediately and animate only the new surface,
                // when it is new: one open tool swapped for another keeps the
                // panel on screen, and fading it out and back for a tab press
                // blinked the whole glass (and the top's switcher inside it).
                surface.alphaValue = switching ? 1 : 0
                let margin = (panel.contentView as? DockContentView)?.shadowMargin ?? 0
                // Top tools differ in height: a switch slides the panel to the new one's.
                if switching, edge == .top { slideTop(to: frame) } else { panel.setFrame(frame.insetBy(dx: -margin, dy: -margin), display: true) }
                panel.alphaValue = 1
                panel.orderFrontRegardless()
                panel.contentView?.layoutSubtreeIfNeeded()
                if !switching { NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.16
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    surface.animator().alphaValue = 1
                } }
            } else {
                var morph = false
                if case .expanded = state { morph = wasVisible }
                present(frame: frame, animateFrame: morph)
            }
            state = .expanded(itemID: item.id)
            installDismissMonitors()
        }
    }

    /// The top panel's frame for `item`: as tall as its page says (`ui.fit`),
    /// with the housing above it, and wider by the switcher when it has company.
    private func topFrame(for item: DockItem, items: [DockItem], on screen: NSScreen) -> NSRect {
        let topRail = items.count > 1 ? DockGeometry.topRailWidth : 0
        let width = (floating ? DockGeometry.topContentWidth : DockGeometry.topPanelWidth) + topRail
        var height = DockGeometry.topDefaultHeight
        if let preferred = item.preferredTopHeight {
            // The resident is asked at the width its content will get, and
            // everything `install` and `margined` take off the panel around
            // it is put back around its answer: the margins and the tab
            // rail when this edge holds more than one resident.
            let insets = floating ? NSEdgeInsets() : DockGeometry.contentInsets(for: .top)
            let margins = 2 * DockGeometry.contentMargin
            height = preferred(width - topRail - insets.left - insets.right - margins) + margins
            if topRail > 0 {
                // Never shorter than its own switcher.
                let tabs = CGFloat(items.count)
                height = max(height, 2 * DockGeometry.topTabInset + tabs * DockGeometry.topTabSize + (tabs - 1) * DockGeometry.topTabSpacing)
            }
        }
        // The housing's height is added rather than taken out of the content.
        let size = NSSize(width: width, height: height + topContentInset)
        return floating
            ? DockGeometry.floatingTopFrame(contentSize: size, screenFrame: screen.frame,
                                            notch: DockGeometry.notchRect(on: screen),
                                            menuBarHeight: DockGeometry.menuBarHeight(of: screen))
            : DockGeometry.expandedFrame(.top, contentSize: size, on: screen)
    }

    /// The open top panel follows its tool's height when the page asks for a
    /// new one (`ui.fit` after a redraw), sliding to it rather than jumping.
    func refit(itemID: String) {
        guard edge == .top, state == .expanded(itemID: itemID), let screen = activeScreen else { return }
        let items = dockItems()
        guard let item = items.first(where: { $0.id == itemID }) else { return }
        slideTop(to: topFrame(for: item, items: items, on: screen))
    }

    /// The window's frame animates, not a view's: each step lays the glass out
    /// at its real size, so its shape never runs ahead of the panel.
    /// The top's switcher plate moves on the same curve (`DockRoundTabs`), so the two read as one motion.
    private func slideTop(to frame: NSRect) {
        let margin = (panel.contentView as? DockContentView)?.shadowMargin ?? 0
        let target = frame.insetBy(dx: -margin, dy: -margin)
        guard panel.frame != target else { return }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { panel.setFrame(target, display: true); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 0.9, 0.24, 1)
            panel.animator().setFrame(target, display: true)
        }
    }

    /// Tabs beside the content, so switching items never means collapsing
    /// first. Skipped for a single item: one tab is chrome naming the thing you
    /// are already looking at.
    /// The panel's contents when an edge holds more than one resident: the
    /// active tool, and the rail for switching to another.
    ///
    /// Laid out with plain constraints rather than an `NSStackView`, after that
    /// stack got this wrong twice in two different ways. It centres arranged
    /// views at their intrinsic size on the cross axis, and an `NSHostingView`'s
    /// intrinsic size is whatever its SwiftUI content would ideally be — so the
    /// content took its own height instead of the panel's, and the folder hub's
    /// chips sat halfway down an empty panel with its files cut off. Pinning
    /// each view to the stack's cross axis fixed that until the rail's own
    /// intrinsic height stopped being flexible, at which point the negotiation
    /// went wrong again in the other direction and the content collapsed to a
    /// couple of lines.
    ///
    /// None of that is a mystery worth keeping: there are two subviews and the
    /// geometry is completely known. The rail is a fixed `stripMaxBreadth` on
    /// the bezel side, the content takes the rest, and both run the panel's
    /// full length. Nothing here negotiates.
    private func expandedView(items: [DockItem], active: DockItem) -> NSView {
        selection = DockPick(active.id)
        builtFaces = Face.of(items)
        let resident = slot(for: active)
        let content = edgeSurface(edge == .top ? topBody(resident, items: items, active: active) : resident)
        expandedSurface = content
        if edge == .top { return content }

        let tabs = hostingView(
            DockTabStrip(
                items: items,
                selection: selection,
                edge: edge,
                inPanel: true,
                onPull: { [weak self] id in
                    self?.transition(to: .expanded(itemID: id))
                },
                onMove: { [weak self] in self?.reorder($0) }
            ) { [weak self] id in
                guard let self else { return }
                self.transition(to: Self.stateAfterTabClick(id, in: self.state))
            },
            dropsOn: items,
            // A file from the tool that is open, held over another's tab, opens that one to drop it in.
            onSpring: { [weak self] id in
                guard let self, case .expanded(let open) = self.state, open != id else { return }
                self.springOpen(id)
            }
        )

        let strip = edgeSurface(tabs, toolbar: true)
        let container = NSView()
        for view in [content, strip] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }

        let breadth = Self.railBreadth(edge: edge, items: items)
        var rules: [NSLayoutConstraint] = []
        if edge == .top {
            // The rail hangs under the notch, the content fills the rest.
            rules = [
                strip.topAnchor.constraint(equalTo: container.topAnchor),
                strip.heightAnchor.constraint(equalToConstant: breadth),
                strip.centerXAnchor.constraint(equalTo: container.centerXAnchor),
                strip.widthAnchor.constraint(equalToConstant: DockGeometry.stripLength(tabBreadths: items.map(\.tabBreadth), edge: edge)),
                content.topAnchor.constraint(equalTo: strip.bottomAnchor, constant: 8),
                content.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ]
        } else {
            // The rail hugs the bezel; on a right dock that is the right side.
            let bezelIsTrailing = edge == .right
            let width = strip.widthAnchor.constraint(equalToConstant: breadth)
            railBreadth = width
            rules = [
                width,
                bezelIsTrailing
                    ? strip.trailingAnchor.constraint(equalTo: container.trailingAnchor)
                    : strip.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                bezelIsTrailing
                    ? content.leadingAnchor.constraint(equalTo: container.leadingAnchor)
                    : content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                bezelIsTrailing
                    ? content.trailingAnchor.constraint(equalTo: strip.leadingAnchor, constant: -8)
                    : content.leadingAnchor.constraint(equalTo: strip.trailingAnchor, constant: 8),
                strip.topAnchor.constraint(equalTo: container.topAnchor),
                strip.heightAnchor.constraint(equalToConstant: DockGeometry.stripLength(tabCount: items.count, edge: edge)),
                content.topAnchor.constraint(equalTo: strip.topAnchor, constant: DockGeometry.toolbarFlare),
                content.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ]
        }
        NSLayoutConstraint.activate(rules)
        return container
    }

    /// The Glass look's open side dock: the round buttons where the strip had
    /// them, and the tool's own rounded panel beside them. Rects are the
    /// window's own coordinates.
    private func floatingSideView(items: [DockItem], active: DockItem, column: NSRect, panel rect: NSRect,
                                  flyOut: Bool) -> NSView {
        selection = DockPick(active.id)
        builtFaces = Face.of(items)
        let content = edgeSurface(slot(for: active))
        expandedSurface = content
        let orbs = DockOrbs.column(
            items: items, selection: selection,
            // A file from the open tool, held over another's button, opens that one to drop it in.
            onSpring: { [weak self] id in
                guard let self, case .expanded(let open) = self.state, open != id else { return }
                self.springOpen(id)
            },
            onFiles: { [weak self] id, urls in self?.deliver(urls, to: id) },
            onMove: { [weak self] in self?.reorder($0) }
        ) { [weak self] id in
            guard let self else { return }
            self.transition(to: Self.stateAfterTabClick(id, in: self.state))
        }
        orbColumn = orbs
        let container = FramedLayoutView()
        container.place(orbs, at: column)
        container.place(content, at: rect)
        if flyOut { DispatchQueue.main.async { DockOrbs.flyOut(orbs, from: self.edge) } }
        return container
    }

    /// The top panel's resident with its tools in a column beside it, inside
    /// the same glass. One tool alone needs no button for itself.
    private func topBody(_ resident: NSView, items: [DockItem], active: DockItem) -> NSView {
        guard items.count > 1 else { return resident }
        let rail = hostingView(DockRoundTabs(items: items, selection: selection,
                                             onMove: { [weak self] in self?.reorder($0) }) { [weak self] id in
            guard let self else { return }
            self.transition(to: Self.stateAfterTabClick(id, in: self.state))
        })
        // As ChatGPT's sidebar and a page's own `.rail` (DESIGN.md 19, Vadim 2026-12-15): the buttons on a lighter
        // ground, the page on a darker area that runs to the glass, its leading corners slightly round.
        // Its other corners are the panel's: the container clips them to the glass, and the flared panel's own path does.
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(white: 1, alpha: 0.05).cgColor
        container.layer?.cornerRadius = floating ? pageRadius : 0
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = floating
        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor(white: 0, alpha: 0.24).cgColor
        card.layer?.cornerRadius = DockGeometry.paneCornerRadius
        card.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        card.layer?.cornerCurve = .continuous
        card.layer?.masksToBounds = true
        for view in [rail, card] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
        resident.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(resident)
        let flare = floating ? 0 : DockGeometry.contentInsets(for: .top).left
        NSLayoutConstraint.activate([
            rail.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: flare),
            rail.widthAnchor.constraint(equalToConstant: DockGeometry.topRailWidth),
            // At the top, level with the page's 12pt gutter (Vadim, 2026-12-14). Centred on the page, the
            // buttons moved out from under the pointer whenever a switch changed its height.
            rail.topAnchor.constraint(equalTo: container.topAnchor, constant: topContentInset + DockGeometry.topTabInset),
            rail.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor),
            card.leadingAnchor.constraint(equalTo: rail.trailingAnchor),
            card.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -flare),
            card.topAnchor.constraint(equalTo: container.topAnchor, constant: topContentInset),
            card.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            // The resident keeps its own margins (the housing above it, the flare beside it): the page is the card.
            resident.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: -flare),
            resident.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: flare),
            resident.topAnchor.constraint(equalTo: card.topAnchor, constant: -topContentInset),
            resident.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])
        return container
    }

    private func edgeSurface(_ view: NSView, toolbar: Bool = false) -> NSView {
        let dockEdge = edge
        // Black: the top panel touches its bezel, flush corners flaring in there,
        // rounded below. Glass: every panel is a plain rounded rectangle.
        let flared = !floating && (toolbar || edge == .top)
        let radius = toolbar && !floating ? DockGeometry.toolbarCornerRadius : pageRadius
        let surface = GlassHostView(
            frame: panel.contentView?.bounds ?? .zero,
            cornerRadius: radius,
            tintColor: nil,
            style: .regular,
            cornerPath: flared ? { toolbar ? DockGeometry.toolbarPath(for: dockEdge, in: $0) : DockGeometry.panelPath(for: dockEdge, in: $0) } : nil,
            liquidGlass: true,
            materialAppearance: NSAppearance(named: .darkAqua),
            solidColor: floating ? nil : .black
        )
        view.translatesAutoresizingMaskIntoConstraints = false
        surface.contentView.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: surface.contentView.leadingAnchor,
                                          constant: toolbar && edge == .top ? DockGeometry.inverseCornerRadius : 0),
            view.trailingAnchor.constraint(equalTo: surface.contentView.trailingAnchor,
                                           constant: toolbar && edge == .top ? -DockGeometry.inverseCornerRadius : 0),
            view.topAnchor.constraint(equalTo: surface.contentView.topAnchor),
            view.bottomAnchor.constraint(equalTo: surface.contentView.bottomAnchor),
        ])
        return surface
    }

    /// The corner radius of the surface a tool's page sits on.
    private var pageRadius: CGFloat {
        floating ? DockGeometry.floatCornerRadius : edge == .top ? DockGeometry.panelCornerRadius : 12
    }

    /// The open dock's page area, showing `item`.
    private func slot(for item: DockItem) -> NSView {
        let slot = DockPageSlot(id: item.id, page: residentBox(item))
        pageSlot = slot
        return slot
    }

    /// A tool's page, held off the glass, drawing its edge shapes concentric with the panel's corners.
    private func residentBox(_ item: DockItem) -> NSView {
        let view = item.makeView()
        func page(in view: NSView) -> WebGizmoView? { view as? WebGizmoView ?? view.subviews.lazy.compactMap(page).first }
        page(in: view)?.windowRadius = pageRadius
        page(in: view)?.menuItems = { [weak self] in self?.pageMenu(item.id) ?? [] }
        return margined(view, top: topContentInset)
    }

    /// A tool's right-click menu on an edge, above the page's own items. Pin first, the one people
    /// came for: checked and filled while the tool stays open, the same switch as its pin on the
    /// Edges page. Then Close.
    private func pageMenu(_ id: String) -> [NSMenuItem] {
        let pinned = isPinned(id)
        return [
            ActionMenuItem("Pin", checked: pinned, symbol: pinned ? "pin.fill" : "pin") { [weak self] in
                guard let self else { return }
                self.store.setDismissal(pinned ? .autoHide : .pinned, of: id, on: self.edge)
            },
            // After the menu is gone: this closes the very page whose menu it is.
            ActionMenuItem("Close", symbol: "xmark") { [weak self] in
                DispatchQueue.main.async { self?.transition(to: .hidden) }
            },
        ]
    }

    /// The resident's view, held off the glass on every side.
    ///
    /// Here rather than inside each tool, and only around the tool: the tab rail
    /// hugs the bezel by design, so it may not inherit this. See `DockGeometry.contentMargin`.
    private func margined(_ view: NSView, top extra: CGFloat = 0) -> NSView {
        let box = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(view)
        let margin = DockGeometry.contentMargin
        // The top panel's flare pulls its sides in; its resident stays clear of it.
        let side = margin + (floating ? 0 : DockGeometry.contentInsets(for: edge).left)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: edge == .top ? side : margin),
            view.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: edge == .top ? -side : -margin),
            view.topAnchor.constraint(equalTo: box.topAnchor, constant: margin + extra),
            view.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -margin),
        ])
        return box
    }

    private func hostingView(_ view: some View) -> NSView {
        let host = FirstMouseHostingView(rootView: view)
        host.translatesAutoresizingMaskIntoConstraints = false
        return host
    }

    /// A tab strip that files can be brought to: the tab under the file springs open, and
    /// a drop on it goes to that tool. The strip centres its tabs along its length, so the
    /// tab under a point is worked out from the same sizes it lays them out with.
    private func hostingView(_ view: some View, dropsOn items: [DockItem], onSpring: @escaping (String) -> Void) -> NSView {
        let host = DropHostingView(rootView: view)
        host.translatesAutoresizingMaskIntoConstraints = false
        let edge = edge
        host.target = { [weak host, weak self] point in
            // As the strip stands now: its tabs may have been dragged into another order since it was built.
            let items = self?.dockItems() ?? items
            guard let host, !items.isEmpty else { return nil }
            let extent = DockGeometry.tabExtent(for: edge), spacing = DockGeometry.tabSpacing
            let total = CGFloat(items.count) * extent + CGFloat(items.count - 1) * spacing
            // Along the strip, from its first tab: down a side strip (AppKit's y grows up), across the top one.
            let along = edge == .top ? point.x - (host.bounds.width - total) / 2 : (host.bounds.height + total) / 2 - point.y
            guard along >= 0, along <= total else { return nil }
            let index = min(Int(along / (extent + spacing)), items.count - 1)
            return items[index].id
        }
        host.onSpring = onSpring
        host.onFiles = { [weak self] id, urls in self?.deliver(urls, to: id) }
        return host
    }

    // MARK: - Window

    private func present(frame: NSRect, animateFrame: Bool) {
        let margin = (panel.contentView as? DockContentView)?.shadowMargin ?? 0
        let frame = frame.insetBy(dx: -margin, dy: -margin)
        // A floating panel arrives by its content's layer, not by the window:
        // animating a fresh window's alpha and frame showed the glass whole on
        // the first frame (recorded at 60 fps: nothing, then all of it), which
        // read as the top panel snapping open. The round buttons already move
        // this way, and the glass follows its ancestor's layer (DESIGN.md §9).
        if floating, !animateFrame, let layer = glass?.layer {
            panel.setFrame(frame, display: true)
            panel.alphaValue = 1
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.orderFrontRegardless()
            let drift: CGFloat = 14
            let slide = CABasicAnimation(keyPath: edge == .top ? "transform.translation.y" : "transform.translation.x")
            // AppKit's y grows upward, so the top panel starts a little above where it lands.
            slide.fromValue = edge == .top ? drift : edge == .left ? -drift : drift
            slide.toValue = 0
            slide.isAdditive = true
            slide.duration = 0.36
            slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.9, 0.3, 1)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.24
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for animation in [slide, fade] { animation.fillMode = .backwards }
            layer.add(slide, forKey: "arrive")
            layer.add(fade, forKey: "arriveFade")
            return
        }
        if !animateFrame {
            // Every edge arrives out of its own bezel, the top one downward.
            panel.setFrame(retracted(frame), display: false)
            panel.alphaValue = 0
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animateFrame ? 0.2 : 0.16
            // Decelerating rather than `.easeOut`: the panel arrives from
            // off-screen at speed and settles, which reads as coming out of the
            // bezel instead of being placed there.
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 0.9, 0.24, 1)
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = 1
        }
    }

    /// Where a window arrives from and leaves to. Black comes all the way out
    /// of its bezel; a floating Glass panel only drifts a little toward its
    /// edge as it fades, since it was never part of the bezel.
    private func retracted(_ frame: NSRect) -> NSRect {
        guard floating else { return DockGeometry.offscreenFrame(frame, for: edge) }
        let drift: CGFloat = 16
        switch edge {
        case .top: return frame.offsetBy(dx: 0, dy: drift)
        case .left: return frame.offsetBy(dx: -drift, dy: 0)
        case .right: return frame.offsetBy(dx: drift, dy: 0)
        }
    }

    /// Every dock leaves the way it came: back into its own bezel, fading as
    /// it goes.
    ///
    /// Never a shrink — liquid glass takes its shape from the model frame and
    /// teleports on frame-one of a *resizing* close, popping a disc at the
    /// centre; the ring paid for that lesson already. A pure translation is a
    /// different animal: the window moves, the glass keeps its own geometry
    /// inside it, and nothing has a new shape to snap to. Measured from
    /// `panel.frame` rather than from the frame the dock opened at.
    private func fadeOut() {
        // The Glass look's buttons go back the way they came, last out first
        // in, while the panel beside them leaves toward the same edge.
        if floating, edge != .top, let orbs = orbColumn, orbs.window === panel {
            let duration = DockOrbs.flyBack(orbs, to: edge)
            if let surface = expandedSurface, surface.window === panel { leave(surface) }
            DispatchQueue.main.asyncAfter(deadline: .now() + max(duration, Self.leaveDuration)) { [weak self] in self?.finishHiding() }
            return
        }
        // A floating panel leaves the way `present` brought it, by its layer, never the window's frame
        // and alpha (DESIGN.md §12): those were stepped on the main thread and jumped.
        if floating, let host = glass, host.window === panel {
            leave(host)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.leaveDuration) { [weak self] in self?.finishHiding() }
            return
        }
        let retract = retracted(panel.frame)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = floating ? 0.24 : 0.22
            // Accelerating away, the exact mirror of `present`'s decelerating
            // arrival: a panel that leaves the way it came reads as one thing
            // moving, not as two effects sharing an edge.
            context.timingFunction = CAMediaTimingFunction(
                controlPoints: 0.5, 0, 0.84, 0.4
            )
            panel.animator().setFrame(retract, display: true)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            self?.finishHiding()
        }
    }

    /// How long a floating panel takes to leave: shorter than its 0.36 s arrival, as exits are.
    private static let leaveDuration: TimeInterval = 0.2

    /// The mirror of `present`'s arrival: drifting 10pt back toward its edge while it fades,
    /// accelerating away. Held at the end, for the glass to be removed or called back (`comeBack`).
    private func leave(_ view: NSView) {
        guard let layer = view.layer else { return }
        let drift: CGFloat = 10
        let slide = CABasicAnimation(keyPath: edge == .top ? "transform.translation.y" : "transform.translation.x")
        slide.fromValue = 0
        // AppKit's y grows upward, so the top panel rises into the menu bar.
        slide.toValue = edge == .left ? -drift : drift
        slide.isAdditive = true
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? Float(view.alphaValue)
        fade.toValue = 0
        for animation in [slide, fade] {
            animation.duration = Self.leaveDuration
            animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 1, 1)
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
        }
        layer.add(slide, forKey: "leave")
        layer.add(fade, forKey: "leaveFade")
    }

    /// A panel on its way out brought back from wherever it is on screen now.
    private func comeBack(_ view: NSView) {
        view.alphaValue = 1
        guard let layer = view.layer else { return }
        let key = edge == .top ? "transform.translation.y" : "transform.translation.x"
        let shift = (layer.presentation()?.value(forKeyPath: key) as? NSNumber)?.doubleValue ?? 0
        let opacity = layer.presentation()?.opacity ?? 0
        layer.removeAnimation(forKey: "leave")
        layer.removeAnimation(forKey: "leaveFade")
        let slide = CABasicAnimation(keyPath: key)
        slide.fromValue = shift
        slide.toValue = 0
        slide.isAdditive = true
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity
        fade.toValue = 1
        for animation in [slide, fade] {
            animation.duration = 0.16
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        }
        layer.add(slide, forKey: "comeBack")
        layer.add(fade, forKey: "comeBackFade")
    }

    private func finishHiding() {
        // Only if nothing re-presented in the meantime: a result opened
        // during this fade would otherwise be ordered out by it.
        guard state == .hidden else { return }
        panel.orderOut(nil)
        // Torn down, not just hidden: a hosted SwiftUI view keeps its
        // lifecycle tasks while it is in a window, and a resident's
        // onRefresh loop ran every ten seconds for seven minutes with
        // nothing on screen (tester1 round 6, N3). Hidden means gone;
        // the next reveal installs a fresh view, as it always did.
        glass?.removeFromSuperview()
        glass = nil
    }

    /// `holdPrevious` keeps the outgoing surface on top for a few frames: a
    /// web page moved into a new hierarchy draws nothing on its first frame,
    /// and one open tool swapped for another showed that blank frame as a blink.
    private func install(view: NSView, isTabStrip: Bool = false, separateSurfaces: Bool = false,
                         holdPrevious: Bool = false) {
        guard let root = panel.contentView else { return }
        let previous = glass
        // Every earlier host, including one still held for a switch's page: the root holds nothing else.
        if !holdPrevious { root.subviews.forEach { $0.removeFromSuperview() } }
        let contentRoot = root as? DockContentView
        contentRoot?.shadowMargin = !isTabStrip ? 64 : floating ? DockGeometry.floatShadowMargin : 0
        panel.ignoresMouseEvents = false
        let hostBounds = contentRoot?.dockBounds ?? root.bounds
        let dockEdge = edge
        let host = GlassHostView(
            frame: hostBounds,
            // The top's surface shapes itself (`edgeSurface`); this transparent host must not round it off.
            cornerRadius: isTabStrip ? DockGeometry.toolbarCornerRadius : edge == .top ? 0 : 12,
            tintColor: nil,
            style: .regular,
            cornerPath: isTabStrip ? { DockGeometry.toolbarPath(for: dockEdge, in: $0) } : nil,
            liquidGlass: true,
            // Glass's round buttons are glass each; the window under them is nothing.
            transparent: separateSurfaces || floating,
            materialAppearance: NSAppearance(named: .darkAqua),
            solidColor: floating ? nil : .black
        )
        // No autoresizing mask and no constraints: `DockContentView` sets this
        // frame to its own bounds on every resize, which is the only one of the
        // three that survives an interrupted frame animation. See its doc.
        root.addSubview(host)
        host.frame = hostBounds
        // Hidden rather than under the old one: two glasses stacked read darker.
        if holdPrevious, previous != nil { host.alphaValue = 0 }
        glass = host


        // Keep the content off the flare: the shape pulls in by
        // `inverseCornerRadius` on the bezel side. The top's flare is inside its
        // own surface, which clears it there (`margined`).
        let insets = floating ? NSEdgeInsets()
            : isTabStrip && edge != .top
            ? NSEdgeInsets(top: DockGeometry.toolbarInset, left: 0, bottom: DockGeometry.toolbarInset, right: 0)
            : edge == .top ? NSEdgeInsets() : DockGeometry.contentInsets(for: edge)
        let topInset = insets.top
        view.translatesAutoresizingMaskIntoConstraints = false
        host.contentView.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(
                equalTo: host.contentView.leadingAnchor,
                constant: insets.left
            ),
            view.trailingAnchor.constraint(
                equalTo: host.contentView.trailingAnchor,
                constant: -insets.right
            ),
            view.topAnchor.constraint(equalTo: host.contentView.topAnchor, constant: topInset),
            view.bottomAnchor.constraint(
                equalTo: host.contentView.bottomAnchor,
                constant: -insets.bottom
            ),
        ])
        if holdPrevious, let previous {
            Self.whenDrawn(view) { [weak host, weak previous] in
                previous?.removeFromSuperview()
                host?.alphaValue = 1
            }
        }
    }

    /// Runs `done` once `view`'s web page has drawn in its new window, which a moved page does not
    /// on its first frame: on screen WebKit presents within a frame or two (1 to 16 ms measured).
    /// Never before one frame, never after 50 ms, and at 50 ms when there is no page or no hook.
    static func whenDrawn(_ view: NSView, _ done: @escaping @MainActor () -> Void) {
        final class Once { var done: (@MainActor () -> Void)? }
        let once = Once()
        once.done = done
        let fire = { MainActor.assumeIsolated { let run = once.done; once.done = nil; run?() } }
        let start = CACurrentMediaTime()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: fire)
        let hook = NSSelectorFromString("_doAfterNextPresentationUpdate:") // WebKit SPI; absent means the 50 ms above
        guard let page = webView(in: view), page.responds(to: hook) else { return }
        let drawn: @convention(block) () -> Void = {
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, 1.0 / 60 - (CACurrentMediaTime() - start)), execute: fire)
        }
        page.perform(hook, with: drawn)
    }

    private static func webView(in view: NSView) -> WKWebView? {
        if let page = view as? WKWebView { return page }
        for child in view.subviews { if let page = webView(in: child) { return page } }
        return nil
    }

    // MARK: - Dismiss

    /// Escape and clicks outside, the same pair `RadialMenuController` installs.
    /// Global monitors never see our own events, so a click inside the dock is
    /// not a click outside it.
    private func installDismissMonitors() {
        removeDismissMonitors()
        var monitors: [Any?] = []
        // A click elsewhere dismisses a peek, but not a dock the user opened —
        // clicking into another app is how you *use* what is on that edge.
        if !staysOpen {
            monitors.append(NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.transition(to: .hidden) }
            })
        }
        // Escape closes the dock, unless a modal alert is up: then it is the
        // alert's Cancel, and swallowing it here closed the dock and left the
        // alert standing over nothing.
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, NSApp.modalWindow == nil else { return }  // Escape
            Task { @MainActor [weak self] in self?.transition(to: .hidden) }
        })
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, NSApp.modalWindow == nil else { return event }
            Task { @MainActor [weak self] in self?.transition(to: .hidden) }
            return nil
        })
        dismissMonitors = monitors.compactMap { $0 }
    }

    private func removeDismissMonitors() {
        dismissMonitors.forEach(NSEvent.removeMonitor)
        dismissMonitors = []
    }
}

/// The page area of an open dock, where a tab switch happens. The glass and its buttons stay;
/// the old page fades out from the click's frame, quickly, and the new one fades in once it has
/// drawn, a little slower, so two pages never sit half on half (DESIGN.md §12). Each tool has one
/// live page, so a page still fading out is faded back where it is: moving it would blank it.
final class DockPageSlot: NSView {
    private struct Page {
        let id: String
        let box: NSView
        let bottom: NSLayoutConstraint
        let height: NSLayoutConstraint
    }
    private var pages: [Page] = []
    private var currentID: String

    init(id: String, page: NSView) {
        currentID = id
        super.init(frame: .zero)
        wantsLayer = true
        // A page leaving a top panel that slides shorter keeps its height and is cut off here. Through
        // `clipsToBounds`: from macOS 14 AppKit sets the layer's `masksToBounds` from it.
        clipsToBounds = true
        add(page, id: id)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Clicks and scrolls go to the page being shown, never to one fading out above it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let page = pages.first(where: { $0.id == currentID })?.box else { return nil }
        return page.hitTest(convert(point, from: superview))
    }

    /// Shows `id`'s page; `make` builds it unless it is still here, fading out, when `reused` runs
    /// instead: the tool hears it was shown either way.
    func show(_ id: String, make: () -> NSView, reused: () -> Void) {
        guard id != currentID else { return }
        let old = currentID
        currentID = id
        for page in pages where page.id == old {
            // Still waiting to draw, so never seen: it goes at once.
            if page.box.alphaValue == 0 { remove(page.box) } else { fade(page, in: false) }
        }
        if let back = pages.first(where: { $0.id == id }) {
            fade(back, in: true)
            return reused()
        }
        let box = make()
        box.alphaValue = 0
        add(box, id: id)
        EdgeDockController.whenDrawn(box) { [weak self, weak box] in
            guard let self, let box, self.currentID == id, let page = self.pages.first(where: { $0.box === box }) else { return }
            self.fade(page, in: true)
        }
    }

    private func add(_ box: NSView, id: String) {
        box.translatesAutoresizingMaskIntoConstraints = false
        box.wantsLayer = true
        addSubview(box)
        let page = Page(id: id, box: box, bottom: box.bottomAnchor.constraint(equalTo: bottomAnchor),
                        height: box.heightAnchor.constraint(equalToConstant: 0))
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: leadingAnchor),
            box.trailingAnchor.constraint(equalTo: trailingAnchor),
            box.topAnchor.constraint(equalTo: topAnchor),
            page.bottom,
        ])
        pages.append(page)
    }

    private func remove(_ box: NSView) {
        box.removeFromSuperview()
        pages.removeAll { $0.box === box }
    }

    /// From wherever the page is on screen now, so a switch made mid-fade carries on from there.
    private func fade(_ page: Page, in entering: Bool) {
        let box = page.box
        // A leaving page keeps its height while the top panel slides to the next tool's.
        if entering {
            page.height.isActive = false
            page.bottom.isActive = true
        } else {
            page.height.constant = box.frame.height
            page.bottom.isActive = false
            page.height.isActive = true
        }
        let from = box.layer?.presentation()?.opacity ?? Float(box.alphaValue)
        let target: CGFloat = entering ? 1 : 0
        box.alphaValue = target
        guard let layer = box.layer else { return }
        CATransaction.begin()
        if !entering {
            CATransaction.setCompletionBlock { [weak self, weak box] in
                MainActor.assumeIsolated {
                    // Not while another fade runs on it: this completion can come late, from a fade-out
                    // cut short by a switch back, after a switch away has started a new one.
                    guard let self, let box, box.alphaValue == 0, box.layer?.animation(forKey: "switch") == nil,
                          self.pages.first(where: { $0.box === box })?.id != self.currentID else { return }
                    self.remove(box)
                }
            }
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = Float(target)
        fade.duration = entering ? 0.2 : 0.12
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.9, 0.3, 1)
        layer.add(fade, forKey: "switch")
        CATransaction.commit()
    }
}
