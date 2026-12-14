import AppKit
import SwiftUI

/// One thing a dock can hold.
///
/// A struct with a closure rather than a protocol: `NSView` is the only thing a
/// dock ever needs from its contents, and a protocol with one conformer is a
/// shape waiting for a second. A built-in's surface, a gizmo's run card, and in
/// time a gizmo's own rendered output all arrive through `makeView`, and the
/// dock cannot tell them apart.
struct DockItem {
    /// Stable across launches: `web.<gizmo id>`.
    let id: String
    let title: String
    /// The same icon type the ring draws, not an SF Symbol name: five built-ins
    /// wear bundled Phosphor art, and inventing SF Symbol stand-ins for them
    /// would put a different glyph in the dock than on the ring button.
    let icon: RingIconKind
    /// How tall a top dock should be for this resident, asked at the width its
    /// content will get; `nil` takes the dock's default. Only the folder hub
    /// answers: its cards are squares as wide as their column, so "show two
    /// rows" is a height nobody but the hub can work out, and only once the
    /// width is known. A side dock never asks — it runs as tall as the screen
    /// allows, and two rows of cards on a 580pt edge would be a shelf with
    /// its bottom half missing.
    var preferredTopHeight: ((_ contentWidth: CGFloat) -> CGFloat)? = nil
    /// Files dropped on this tab, handed to the tool as if dropped on its page; nil when it takes none.
    var receiveFiles: (([String]) -> Void)? = nil
    /// Told that the tool is shown again without `makeView`: a switch back to it while its page
    /// was still fading out keeps that page. `makeView` tells it itself.
    var reshow: (() -> Void)? = nil
    let makeView: () -> NSView

    /// Across the strip: every tab is the same size, its icon and nothing
    /// else (an edge tab showed a value under it until 2026-09-23).
    var tabBreadth: CGFloat { DockGeometry.tabSize }
}

/// Which tool an open dock shows. Its buttons observe it, so a tab press lights
/// the new button on the click's frame while the glass around them stays put
/// (DESIGN.md §6, §12). One per built dock; the controller sets it, nothing else.
final class DockPick: ObservableObject {
    @Published var id: String?
    init(_ id: String?) { self.id = id }

    /// The open tool's fill and a hovered one's, in the ink of the glass under them: light on glass
    /// over a dark desktop, grey on glass gone light over a bright one, where white vanished.
    static let fill = FlowTheme.ink.opacity(0.18)
    static let hover = FlowTheme.ink.opacity(0.08)
}
