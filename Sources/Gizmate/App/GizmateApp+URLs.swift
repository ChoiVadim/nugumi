import AppKit

/// `gizmate://` links: how Terminal, Shortcuts, a Stream Deck or a launcher
/// start a gizmo (`WebGizmos.openURL`). Web links and pages come here too when
/// the person made Gizmate the default browser (`gizmate.links`).
extension GizmateApp {
    func application(_ application: NSApplication, open urls: [URL]) {
        let sender = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value
        for url in urls {
            if ["http", "https"].contains(url.scheme) || (url.isFileURL && ["html", "htm", "xhtml"].contains(url.pathExtension.lowercased())) {
                LinksComponent.route(url, fromPID: sender)
            } else {
                _ = WebGizmos.shared.openURL(url)
            }
        }
    }
}
