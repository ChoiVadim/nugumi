import AppKit
import Combine
import SwiftUI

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
        // (tester2, `docs/qa/reports/2026-09-16-tester2-round2.md`). What is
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
    private weak var host: (any SettingsHost)?
    private let panel: EdgeDockPanel
    private var glass: GlassHostView?
    private var state: DockState = .hidden
    private var pointerLeftTimer: Timer?
    private var dismissMonitors: [Any] = []
    private var railBreadth: NSLayoutConstraint?
    /// The closeness the strip was last sized for, so a badge change keeps
    /// the strip at the pointer's reach rather than snapping it fully out.
    private var stripProximity: CGFloat = 1
    /// Where the pointer and the panel were when a drag on the handle started.
    private var dragStart: NSPoint?
    private var dragStartFrame: NSRect = .zero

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
        return DockGeometry.screen(under: NSEvent.mouseLocation) ?? NSScreen.main
    }

    /// What a top dock has to keep clear at its own top edge.
    ///
    /// The panel deliberately starts at `screenFrame.maxY` so it reads as the
    /// notch growing rather than as a window appearing under it
    /// (`DockGeometry.expandedFrame`) — which means its first menu-bar-height
    /// points are physically behind the housing on a notched Mac. Content
    /// there isn't dim or clipped, it is simply not visible, and the folder
    /// hub's chips landed in exactly that strip. Zero for the side docks,
    /// which have no such overlap to pay for.
    private var topContentInset: CGFloat {
        guard edge == .top, let screen = activeScreen else { return 0 }
        return DockGeometry.menuBarHeight(of: screen)
    }

    init(edge: DockEdge, store: DockStore, host: any SettingsHost) {
        self.edge = edge
        self.store = store
        self.host = host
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
    /// say otherwise — dragged shut by the handle, or Escape. Only the tab strip
    /// still comes and goes with the pointer, and the notch keeps its old
    /// hover-in, hover-out behaviour: it is a peek, not a window.
    private var staysOpen: Bool {
        guard case .expanded(let itemID) = state else { return false }
        return isPinned(itemID)
    }

    /// The user's choice for the tool currently open. Separate from
    /// `staysOpen` because the drag handle is installed while the panel is
    /// still being built, before there is an `.expanded` state for `staysOpen`
    /// to read — and because the tab strip is a peek whatever this says.
    private func isPinned(_ itemID: String) -> Bool {
        store.dismissal(of: itemID) == .pinned
    }

    /// Placement changed. An edge with nothing left on it must not reveal.
    func rebuild() {
        guard store.items(on: edge).isEmpty, WebGizmos.shared.dockItems(on: edge).isEmpty else { return }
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
        // A result is showing: it owns the edge until it closes itself.
        guard transientResult == nil else { return }
        // A menu is open somewhere — see `observeMenuTracking`.
        guard !menuIsTracking else { return }
        if state == .hidden {
            // The zone is on the screen the pointer is on — see `activeScreen`
            // for why it is not `NSScreen.main`'s.
            guard let screen = DockGeometry.screen(under: point) else { return }
            let atBezel = DockGeometry.revealZone(edge, on: screen).contains(point)
            // A side edge peeks from a little way off; only the bezel opens it.
            guard atBezel || (edge != .top && screen.frame.contains(point)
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
            transition(to: edge == .top ? .expanded(itemID: items[0].id) : .strip,
                       initialProximity: proximity)
            return
        }

        guard let screen = activeScreen else { return }
        // A revealed side strip tracks the pointer: the closer it gets to the
        // bezel, the further the tab comes out to meet it. Horizontal distance
        // only — how far down the screen the pointer is says nothing about
        // whether it is heading for this edge.
        if state == .strip, edge != .top {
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
                : Self.distanceToBezel(point, edge: edge, on: screen) < Self.stripHoldDistance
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

    // MARK: - Hosting a result

    /// A result panel routed here instead of floating. It takes the edge over
    /// while it is up, and the edge's own surface comes back when it closes.
    private var transientResult: NSView?

    /// Whether any menu is on screen right now — see `observeMenuTracking`.
    private var menuIsTracking = false

    /// The seam `TranslationPanelController` uses. Weak on the way in, so a dock
    /// that goes away cannot keep a result alive.
    func resultHost() -> ResultSurfaceHost {
        ResultSurfaceHost(
            present: { [weak self] view in self?.presentResult(view) },
            dismiss: { [weak self] in self?.dismissResult() }
        )
    }

    private func presentResult(_ view: NSView) {
        guard let screen = revealScreen() else { return }
        activeScreen = screen
        view.autoresizingMask = [.width, .height]
        // A window still fading out counts as visible: a new result replacing
        // one that closed a moment ago rides in from wherever the old one got
        // to, rather than jumping past the bezel to slide in over it.
        let wasVisible = state != .hidden || panel.isVisible
        transientResult = view
        pointerLeftTimer?.invalidate()
        pointerLeftTimer = nil
        // A result owns the edge until it closes itself (`pointerMoved` refuses
        // to touch a dock while one is up), so it always carries a way out —
        // it is a panel that stays open by definition, whatever the tool that
        // produced it does the rest of the time.
        install(view: margined(view), showsDragHandle: true)
        let size = NSSize(
            width: edge == .top ? 620 : 440,
            // 580 is a request, not a promise: DockGeometry.expandedFrame
            // clamps to the screen's visible height, so a small display gets
            // as much as it has. Raised from 520 for the side edges because a
            // five-section surface did not fit and scrolled its last reading
            // off the bottom; 640 overshot into dead space below the rows.
            height: edge == .top ? 300 : 520
        )
        present(
            frame: DockGeometry.expandedFrame(edge, contentSize: size, on: screen),
            animateFrame: wasVisible
        )
        state = .expanded(itemID: Self.transientID)
        installDismissMonitors()
    }

    private func dismissResult() {
        guard transientResult != nil else { return }
        transientResult = nil
        transition(to: .hidden)
    }

    /// Not a real item id — nothing in `DockCatalog` answers to it, which is
    /// what keeps a hosted result out of the tab strip.
    private static let transientID = "\u{0}result"

    // MARK: - Drag to close

    /// How far toward the bezel the panel must be pulled before letting go
    /// closes it. Short of that it springs back, so a nudge is not a dismissal.
    private static let dragCloseThreshold: CGFloat = 64

    func dragBegan() {
        dragStart = NSEvent.mouseLocation
        dragStartFrame = panel.frame
    }

    /// Measured from the absolute pointer position, not the gesture's own
    /// translation: this moves the window the gesture lives in, and a
    /// translation read inside a moving window compounds with itself.
    func dragChanged() {
        guard let dragStart else { return }
        let offset = bezelwardOffset(from: dragStart)
        panel.setFrame(dragStartFrame.offsetBy(dx: offset.x, dy: offset.y), display: true)
    }

    func dragEnded() {
        guard let start = dragStart else { return }
        let travel = bezelwardOffset(from: start)
        // Only one axis is ever non-zero, so this is that axis's distance.
        let offset = abs(travel.x) + abs(travel.y)
        dragStart = nil
        guard offset < Self.dragCloseThreshold else {
            transition(to: .hidden)
            return
        }
        // Not far enough — put it back rather than leaving it half off-screen.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(dragStartFrame, display: true)
        }
    }

    /// Drag only counts toward the bezel. Pulling a right-hand dock further left
    /// would tear it off its edge, which is not a thing this dock does.
    ///
    /// A point rather than a scalar because the notch closes upward: this used
    /// to measure `x` alone and return zero for `.top`, which was fine while a
    /// top dock could not stay open and so never carried a handle. Now that how
    /// a dock closes is the user's choice, a pinned notch needs the same way out
    /// as a pinned side dock.
    private func bezelwardOffset(from start: NSPoint) -> NSPoint {
        let now = NSEvent.mouseLocation
        switch edge {
        case .right: return NSPoint(x: max(now.x - start.x, 0), y: 0)
        case .left: return NSPoint(x: min(now.x - start.x, 0), y: 0)
        case .top: return NSPoint(x: 0, y: max(now.y - start.y, 0))
        }
    }

    // MARK: - States

    private func dockItems() -> [DockItem] {
        guard let host else { return [] }
        let ids = store.items(on: edge)
        let web = WebGizmos.shared.dockItems(on: edge)
        guard !ids.isEmpty else { return web }
        let catalog = DockCatalog.all(host: host)
        return ids.compactMap { id in catalog.first { $0.id == id } } + web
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
               let proximity = Double(proximityText), let screen = NSScreen.main {
                let distance = (1 - min(max(proximity, 0.001), 1)) * DockGeometry.proximityRange
                let point = NSPoint(x: edge == .right ? screen.frame.maxX - distance : screen.frame.minX + distance,
                                    y: screen.frame.midY)
                debugPresenting = false
                pointerMoved(to: point)
                debugPresenting = true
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
    private var surfaceCloseGeneration = 0

    private func transition(to next: DockState, surfaceDidClose: Bool = false, initialProximity: CGFloat? = nil) {
        guard next != state else { return }
        surfaceCloseGeneration += 1
        let generation = surfaceCloseGeneration
        if next == .strip, case .expanded = state,
           !surfaceDidClose, let surface = expandedSurface {
            // Keep the window and rail fixed while only the resident fades.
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

        case .strip:
            install(view: hostingView(
                DockTabStrip(
                    items: items,
                    activeID: nil,
                    edge: edge
                ) { [weak self] id in
                    self?.transition(to: .expanded(itemID: id))
                }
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
            install(
                view: expandedView(items: items, active: item),
                showsDragHandle: isPinned(item.id),
                separateSurfaces: true
            )
            let width: CGFloat = edge == .top ? 620 : 440
            // Same 580-with-screen-clamp as presentResult above.
            var height: CGFloat = edge == .top ? 300 : 520
            if edge == .top, let preferred = item.preferredTopHeight {
                // The resident is asked at the width its content will get, and
                // everything `install` and `margined` take off the panel around
                // it is put back around its answer: the margins, the drag
                // handle's gutter when pinned, and the tab rail when this edge
                // holds more than one resident.
                let insets = DockGeometry.contentInsets(for: edge)
                let margins = 2 * DockGeometry.contentMargin
                height = preferred(width - insets.left - insets.right - margins) + margins
                    + (isPinned(item.id) ? DockDragHandle.width : 0)
            }
            // The notch's height is added to the panel rather than taken out
            // of it, so a top dock still gets its full height of content.
            let size = NSSize(width: width, height: height + topContentInset
                              + (edge == .top ? DockGeometry.topStripGap : 0))
            let frame = edge == .top
                ? DockGeometry.expandedFrame(edge, contentSize: size, on: screen)
                : DockGeometry.sideExpandedFrame(edge: edge, contentSize: size, tabCount: items.count,
                                                 screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
            if wasVisible, let surface = expandedSurface {
                // The rail is already on screen. Lay out the new window in its
                // final position immediately and animate only the new surface.
                surface.alphaValue = 0
                let margin = (panel.contentView as? DockContentView)?.shadowMargin ?? 0
                panel.setFrame(frame.insetBy(dx: -margin, dy: -margin), display: true)
                panel.alphaValue = 1
                panel.orderFrontRegardless()
                panel.contentView?.layoutSubtreeIfNeeded()
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.16
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    surface.animator().alphaValue = 1
                }
            } else {
                var morph = false
                if case .expanded = state { morph = wasVisible }
                present(frame: frame, animateFrame: morph)
            }
            state = .expanded(itemID: item.id)
            installDismissMonitors()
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
        let resident = margined(active.makeView())
        let content = edgeSurface(resident)
        expandedSurface = content
        // The top edge reveals its resident directly, without a toolbar.
        if edge == .top { return content }

        let tabs = hostingView(
            DockTabStrip(
                items: items,
                activeID: active.id,
                edge: edge,
                inPanel: true,
                onPull: { [weak self] id in
                    self?.transition(to: .expanded(itemID: id))
                }
            ) { [weak self] id in
                guard let self else { return }
                self.transition(to: Self.stateAfterTabClick(id, in: self.state))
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

    private func edgeSurface(_ view: NSView, toolbar: Bool = false) -> NSView {
        let dockEdge = edge
        let surface = GlassHostView(
            frame: panel.contentView?.bounds ?? .zero,
            cornerRadius: toolbar ? DockGeometry.toolbarCornerRadius : 12,
            tintColor: nil,
            style: .regular,
            cornerPath: toolbar ? { DockGeometry.toolbarPath(for: dockEdge, in: $0) } : nil,
            liquidGlass: false,
            materialAppearance: NSAppearance(named: .darkAqua)
        )
        tintEdgeBackdrop(surface.contentView)
        if toolbar { addEdgeShade(to: surface.contentView) }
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

    /// Share both the blur and its dark tint: separate Liquid Glass views
    /// adapt differently to a narrow black toolbar and a large content pane.
    private func tintEdgeBackdrop(_ content: NSView) {
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.42).cgColor
    }

    private func addEdgeShade(to content: NSView) {
        let shade = EdgeGlassShadeView(edge: edge)
        shade.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(shade)
        NSLayoutConstraint.activate([
            shade.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            shade.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            shade.topAnchor.constraint(equalTo: content.topAnchor),
            shade.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    /// The resident's view, held off the glass on every side.
    ///
    /// Here rather than inside each tool, and only around the tool: the tab rail
    /// hugs the bezel by design and the drag handle owns a gutter of its own, so
    /// neither may inherit this. See `DockGeometry.contentMargin`.
    private func margined(_ view: NSView) -> NSView {
        let box = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(view)
        let margin = DockGeometry.contentMargin
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: margin),
            view.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -margin),
            view.topAnchor.constraint(equalTo: box.topAnchor, constant: margin),
            view.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -margin),
        ])
        return box
    }

    private func hostingView(_ view: some View) -> NSView {
        let host = FirstMouseHostingView(rootView: view)
        host.translatesAutoresizingMaskIntoConstraints = false
        return host
    }

    // MARK: - Window

    private func present(frame: NSRect, animateFrame: Bool) {
        let margin = (panel.contentView as? DockContentView)?.shadowMargin ?? 0
        let frame = frame.insetBy(dx: -margin, dy: -margin)
        if !animateFrame {
            // Top hover opens the whole resident, like clicking a side tab.
            // Give it the same short fade at its final geometry; translating
            // the entire shelf (and its shadow margin) makes hover feel late.
            // Side strips still emerge from their bezel.
            panel.setFrame(edge == .top ? frame : DockGeometry.offscreenFrame(frame, for: edge), display: false)
            panel.alphaValue = 0
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animateFrame ? 0.2 : (edge == .top ? 0.08 : 0.16)
            // Decelerating rather than `.easeOut`: the panel arrives from
            // off-screen at speed and settles, which reads as coming out of the
            // bezel instead of being placed there.
            context.timingFunction = CAMediaTimingFunction(
                controlPoints: 0.16, 0.9, 0.24, 1
            )
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = 1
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
    /// `panel.frame` rather than from the frame the dock opened at, which is
    /// what makes this continue a drag-to-close instead of fighting it: a
    /// panel pulled halfway to the bezel by hand carries on in the same
    /// direction from wherever the hand let go.
    private func fadeOut() {
        let retract = DockGeometry.offscreenFrame(panel.frame, for: edge)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            // Accelerating away, the exact mirror of `present`'s decelerating
            // arrival: a panel that leaves the way it came reads as one thing
            // moving, not as two effects sharing an edge.
            context.timingFunction = CAMediaTimingFunction(
                controlPoints: 0.5, 0, 0.84, 0.4
            )
            panel.animator().setFrame(retract, display: true)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            // Only if nothing re-presented in the meantime: a result opened
            // during this fade would otherwise be ordered out by it.
            guard let self, self.state == .hidden else { return }
            self.panel.orderOut(nil)
            // Torn down, not just hidden: a hosted SwiftUI view keeps its
            // lifecycle tasks while it is in a window, and a resident's
            // onRefresh loop ran every ten seconds for seven minutes with
            // nothing on screen (tester1 round 6, N3). Hidden means gone;
            // the next reveal installs a fresh view, as it always did.
            self.glass?.removeFromSuperview()
            self.glass = nil
            self.transientResult = nil
        }
    }

    private func install(view: NSView, showsDragHandle: Bool = false, isTabStrip: Bool = false, separateSurfaces: Bool = false) {
        guard let root = panel.contentView else { return }
        glass?.removeFromSuperview()
        let contentRoot = root as? DockContentView
        contentRoot?.shadowMargin = !isTabStrip ? 64 : 0
        panel.ignoresMouseEvents = false
        let hostBounds = contentRoot?.dockBounds ?? root.bounds
        let dockEdge = edge
        let host = GlassHostView(
            frame: hostBounds,
            cornerRadius: edge == .top ? DockGeometry.panelCornerRadius : (isTabStrip ? DockGeometry.toolbarCornerRadius : 12),
            tintColor: nil,
            style: .regular,
            cornerPath: edge == .top ? { DockGeometry.panelPath(for: dockEdge, in: $0) }
                : (isTabStrip ? { DockGeometry.toolbarPath(for: dockEdge, in: $0) } : nil),
            liquidGlass: false,
            transparent: separateSurfaces,
            materialAppearance: NSAppearance(named: .darkAqua)
        )
        // No autoresizing mask and no constraints: `DockContentView` sets this
        // frame to its own bounds on every resize, which is the only one of the
        // three that survives an interrupted frame animation. See its doc.
        root.addSubview(host)
        host.frame = hostBounds
        glass = host

        if !separateSurfaces { tintEdgeBackdrop(host.contentView) }
        if isTabStrip { addEdgeShade(to: host.contentView) }

        // Keep the content off the flare — the shape pulls in by
        // `inverseCornerRadius` on the bezel side — and, at the top, off the
        // notch as well.
        let insets = isTabStrip && edge != .top
            ? NSEdgeInsets(top: DockGeometry.toolbarInset, left: 0, bottom: DockGeometry.toolbarInset, right: 0)
            : DockGeometry.contentInsets(for: edge)
        let topInset = insets.top + (isTabStrip ? 0 : topContentInset + (edge == .top ? DockGeometry.topStripGap : 0))
        // The handle owns a column, and the content starts after it. It used to
        // be an overlay pinned on top of the content, which meant its hit area
        // ate clicks aimed at the panel underneath and its tooltip appeared in
        // the middle of the text.
        let gutter = showsDragHandle ? DockDragHandle.width : 0
        view.translatesAutoresizingMaskIntoConstraints = false
        host.contentView.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(
                equalTo: host.contentView.leadingAnchor,
                constant: insets.left + (edge == .right ? gutter : 0)
            ),
            view.trailingAnchor.constraint(
                equalTo: host.contentView.trailingAnchor,
                constant: -insets.right - (edge == .left ? gutter : 0)
            ),
            view.topAnchor.constraint(equalTo: host.contentView.topAnchor, constant: topInset),
            view.bottomAnchor.constraint(
                equalTo: host.contentView.bottomAnchor,
                constant: -insets.bottom - (edge == .top ? gutter : 0)
            ),
        ])

        guard showsDragHandle else { return }
        let handle = NSHostingView(rootView: DockDragHandle(
            edge: edge,
            onTap: { [weak self] in self?.transition(to: .hidden) },
            onDragChanged: { [weak self] in self?.dragChanged() },
            onDragBegan: { [weak self] in self?.dragBegan() },
            onDragEnded: { [weak self] in self?.dragEnded() }
        ))
        handle.translatesAutoresizingMaskIntoConstraints = false
        host.contentView.addSubview(handle)
        // On the inner edge — the side away from the bezel, which is the only
        // direction there is anywhere to drag to. For the notch that is the
        // bottom, so the gutter runs across rather than down.
        let content = host.contentView
        let rules: [NSLayoutConstraint]
        switch edge {
        case .top:
            rules = [
                handle.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                handle.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: insets.left),
                handle.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -insets.right),
            ]
        case .left, .right:
            rules = [
                edge == .left
                    ? handle.trailingAnchor.constraint(equalTo: content.trailingAnchor)
                    : handle.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                handle.topAnchor.constraint(equalTo: content.topAnchor, constant: topInset),
                handle.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -insets.bottom),
            ]
        }
        NSLayoutConstraint.activate(rules)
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
