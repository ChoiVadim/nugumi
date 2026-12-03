import AppKit

/// `gizmate://` links: how Terminal, Shortcuts, a Stream Deck or a launcher
/// start a gizmo (`WebGizmos.openURL`).
extension GizmateApp {
    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach { WebGizmos.shared.openURL($0) }
    }
}
