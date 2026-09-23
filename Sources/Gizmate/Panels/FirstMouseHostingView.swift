import AppKit
import SwiftUI

/// The hosting view for SwiftUI content in a panel that is on screen without
/// being key.
///
/// A dock is a `.nonactivatingPanel` that opens on hover, so its window is not
/// key when the first click arrives. AppKit then asks the view under that
/// click whether it wants it or whether it is only there to make the window
/// key, and a plain `NSHostingView` says no. So the first press on a folder
/// chip or a tab was spent on the window, and only the second one landed.
/// `SurfaceCardMouseView` and `FirstMouseButton` already answer yes for the
/// AppKit views they own; this answers for everything SwiftUI draws directly.
///
/// It also takes no safe area. A dock panel near the top of a screen with a
/// notch sits in the screen's top safe area, and each hosting view inset its
/// content by it: a gizmo's panel, one hosting view inside another, opened
/// with some 90pt of empty glass above its first card (2026-09-23).
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    required init(rootView: Content) {
        super.init(rootView: rootView)
        safeAreaRegions = []
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
