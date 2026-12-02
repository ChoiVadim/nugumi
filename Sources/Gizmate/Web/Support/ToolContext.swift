import AppKit
import Foundation

/// A screen area the person dragged out: the picture, and its text when asked for.
struct ToolScreenshot: Equatable {
    let imageURL: URL
    let text: String
}

enum ToolContext {
    /// What is selected in Finder, else the files on the clipboard. The
    /// fallback is the whole story on a Mac where the person declined
    /// Automation access to Finder, and it costs one pasteboard read.
    @MainActor
    static func readFiles() -> [URL] {
        let selected = FinderSelection.current()
        if !selected.isEmpty { return selected }
        let copied = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return copied ?? []
    }
}
