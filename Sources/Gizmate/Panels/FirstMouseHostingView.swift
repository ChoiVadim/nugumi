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
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
