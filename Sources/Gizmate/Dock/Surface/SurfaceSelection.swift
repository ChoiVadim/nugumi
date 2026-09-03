import AppKit
import SwiftUI

/// Multi-select and multi-file drag for a surface's cards, installed by the
/// host through the environment the same way `surfaceActivate` is.
///
/// SwiftUI has no expression for dragging more than one thing: `.onDrag`
/// returns exactly one `NSItemProvider`, and one provider is one item however
/// many representations it registers — `.draggable` is the same shape. Five
/// files out of the shelf is `beginDraggingSession` with five
/// `NSDraggingItem`s, which is AppKit or nothing. So where a host installs
/// this, the card hands its *whole* mouse story to `SurfaceCardMouse` —
/// select, activate and drag together — rather than keep half of it in
/// SwiftUI gestures the overlay would swallow anyway.
struct SurfaceSelection: Equatable {
    /// Always equal, and that is the point.
    ///
    /// This used to carry `ids` and compare on them, which made every click
    /// change the environment value — and an environment value changing
    /// invalidates *every* view that reads it. One file selected therefore
    /// rebuilt all eighty cards, each of which owns an `NSViewRepresentable`
    /// with an AppKit view under the pointer. That is what made a folder feel
    /// slow to click, and what ate the first of a double-click: the second
    /// press landed on a mouse view that had just been torn down and rebuilt
    /// by the first.
    ///
    /// Nothing here holds state of its own. Every closure reads the host's
    /// `@State` through its storage box, so a "stale" one still sees the
    /// current selection and the current rows — which is exactly why it is
    /// safe for this never to count as changed. Which cards are *lit* is a
    /// separate question, answered by a plain `Bool` handed down the view tree
    /// (`SurfaceView.selectedIDs`), so only the two cards that actually
    /// changed re-render.
    static func == (lhs: SurfaceSelection, rhs: SurfaceSelection) -> Bool { true }

    /// Whether this row is lit right now, read live rather than captured, for
    /// `SurfaceCardMouse`'s press handling — Finder's rule that a press on an
    /// already-selected card must not collapse the selection needs the answer
    /// at press time, not at render time.
    var isSelected: (SurfaceRow) -> Bool
    /// A click landed on this row. `command` is held for a toggle; what a
    /// plain click means is the host's to decide, since the host owns both the
    /// selection and the order the rows are in.
    var click: (SurfaceRow, Bool) -> Void
    /// Told when the card's menu moved something on disk — to the Trash, or to
    /// a new name — so the host can stop showing what is gone. `nil` means it
    /// worked.
    var onFilesChanged: ((Error?) -> Void)?
    /// The files a drag starting on this row should carry, in the order shown.
    /// Empty means no drag at all — a row with nothing to hand over must not
    /// start a session that hands over nothing.
    var dragURLs: (SurfaceRow) -> [URL]
}

private struct SurfaceSelectionKey: EnvironmentKey {
    static let defaultValue: SurfaceSelection? = nil
}

extension EnvironmentValues {
    var surfaceSelection: SurfaceSelection? {
        get { self[SurfaceSelectionKey.self] }
        set { self[SurfaceSelectionKey.self] = newValue }
    }
}

/// The AppKit view that owns a selectable card's mouse.
struct SurfaceCardMouse: NSViewRepresentable {
    let row: SurfaceRow
    let selection: SurfaceSelection
    let activate: ((SurfaceRow) -> Void)?
    /// The pointer arrived on, or left, this card. Reported from here rather
    /// than read with `.onHover` on the card underneath: this view covers the
    /// card, and SwiftUI does not deliver hover to content under an AppKit
    /// view, so a `.onHover` there never fired — measured, not assumed.
    let onHover: (Bool) -> Void

    func makeNSView(context: Context) -> SurfaceCardMouseView {
        let view = SurfaceCardMouseView()
        update(view)
        return view
    }

    func updateNSView(_ view: SurfaceCardMouseView, context: Context) {
        update(view)
    }

    /// Re-handed on every render rather than captured once: each closure holds
    /// the selection as it was when the view tree was built, and a card whose
    /// handlers were frozen at first layout would drag whatever was selected
    /// the moment the panel opened.
    private func update(_ view: SurfaceCardMouseView) {
        view.isSelected = { selection.isSelected(row) }
        view.onClick = { command in selection.click(row, command) }
        view.onActivate = { activate?(row) }
        view.urls = { selection.dragURLs(row) }
        view.onFilesChanged = selection.onFilesChanged
        view.onHover = onHover
    }
}

final class SurfaceCardMouseView: NSView, NSDraggingSource {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // A shelf's rows are picked up more often than they are opened — see
        // the double-click note in `SurfaceCard`.
        CursorTrackingView.attach(.openHand, to: self)
    }

    var isSelected: () -> Bool = { false }
    var onClick: (Bool) -> Void = { _ in }
    var onActivate: () -> Void = {}
    var urls: () -> [URL] = { [] }
    var onFilesChanged: ((Error?) -> Void)?
    var onHover: (Bool) -> Void = { _ in }
    private var hoverTracking: NSTrackingArea?

    /// The press a drag would start from, cleared once one has or the button
    /// came back up. Held rather than re-read because `beginDraggingSession`
    /// wants the *mouse-down* event, not the drag that crossed the threshold.
    private var pressed: NSEvent?
    /// A dragging session keeps its source only unowned, and this view's window
    /// closes out from under it by design — the dock hides as soon as the
    /// pointer leaves the panel, which is exactly the gesture a drag *is*. The
    /// self-reference outlives the hosting view so the end-of-session callback
    /// has something to land on.
    private var sessionRetain: SurfaceCardMouseView?
    /// A plain press landed on a card that was already selected, and the
    /// collapse to that one card is waiting to see whether a drag happens.
    private var collapseOnMouseUp = false

    /// The menu currently on screen, held strongly: an `NSMenuItem` targets
    /// its object weakly, so nothing else would keep the actions alive long
    /// enough to be clicked.
    private var menuTarget: FileActionMenu?

    /// The panel is non-activating, so without this the click that reaches a
    /// card from another app is spent activating Gizmate instead.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// `.activeAlways` for the reason `CursorTrackingView` gives: a dock is
    /// hovered while some other app is the active one, and a tracking area
    /// for the active app only would go quiet exactly there.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTracking = area
    }

    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }

    /// Right-click. `urls()` applies Finder's own rule on the way — a card
    /// outside the selection becomes the selection — so the menu is always
    /// about what the user is looking at, never about a selection they left
    /// behind in another folder.
    override func menu(for event: NSEvent) -> NSMenu? {
        let target = FileActionMenu(
            urls: urls(), onFilesChanged: onFilesChanged, windowLevel: window?.level ?? .normal
        )
        menuTarget = target
        return target.makeMenu()
    }

    override func mouseDown(with event: NSEvent) {
        pressed = event
        collapseOnMouseUp = false
        if event.clickCount == 2 {
            onActivate()
        } else if event.modifierFlags.contains(.command) {
            onClick(true)
        } else if isSelected() {
            // Finder's rule, and the whole reason multi-drag works at all: a
            // plain press on an already-selected card must not collapse the
            // selection, because the drag that may follow reads the selection
            // as it stands. Collapsing here is what made every drag carry
            // exactly one file no matter how many were lit. The collapse is
            // still owed — it just waits for a mouse-up no drag intervened in.
            collapseOnMouseUp = true
        } else {
            onClick(false)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed else { return }
        // Three points of slop: a click with a shaky hand is a click, and
        // starting a drag session on it would eat the selection it just made.
        let delta = CGPoint(
            x: event.locationInWindow.x - pressed.locationInWindow.x,
            y: event.locationInWindow.y - pressed.locationInWindow.y
        )
        guard delta.x * delta.x + delta.y * delta.y > 9 else { return }
        self.pressed = nil
        // The press turned out to be a drag, so the collapse it owed is off.
        collapseOnMouseUp = false

        let files = urls()
        guard !files.isEmpty else { return }
        let origin = convert(pressed.locationInWindow, from: nil)
        let items = files.enumerated().map { index, url -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            // The file's own icon, not a snapshot of the card: a card is a
            // ~110pt square, and ten of them cascading under the pointer is a
            // wall. Finder drags icons for the same reason.
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 48, height: 48)
            let step = CGFloat(index) * 6
            item.setDraggingFrame(
                NSRect(x: origin.x - 24 + step, y: origin.y - 24 - step, width: 48, height: 48),
                contents: icon
            )
            return item
        }
        sessionRetain = self
        beginDraggingSession(with: items, event: pressed, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        pressed = nil
        guard collapseOnMouseUp else { return }
        collapseOnMouseUp = false
        onClick(false)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        // What a shelf hands over: a copy anywhere, and the link a Finder
        // alias or a Terminal path drop asks for. Never `.move` — deleting the
        // user's file because a drop target preferred it is not a shelf's call.
        [.copy, .link, .generic]
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        sessionRetain = nil
    }
}
