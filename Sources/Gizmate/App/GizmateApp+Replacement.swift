import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreServices
import CoreText
import CryptoKit
import Darwin
import Foundation
import ServiceManagement
import Sparkle
import SwiftUI
import UserNotifications
import Vision

/// Putting text or a picture where the person's selection was: `gizmate.paste`.
extension GizmateApp {
    /// Which process a replacement has to paste back into.
    ///
    /// Not always the frontmost app any more. A dock is a `.nonactivatingPanel`,
    /// so a note being edited on an edge holds key focus while the app the user
    /// came from is still frontmost — reading `frontmostApplication` there sends
    /// a rewrite of the note into whatever happens to be behind it, and
    /// activates that app to do it.
    var selectionSourcePID: pid_t? {
        if DockSelection.current() != nil {
            return ProcessInfo.processInfo.processIdentifier
        }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    @MainActor
    func replaceCurrentSelection(with translation: String) {
        let cleanTranslation = TextNormalizer.cleanedTranslation(translation)
        guard !cleanTranslation.isEmpty else {
            return
        }
        replaceCurrentSelection(paste: { PasteboardTextInserter.replaceCurrentSelection(with: cleanTranslation) })
    }

    /// A picture in place of the selection, the same way: on the pasteboard
    /// as the items given, ⌘V into the source app, the person's clipboard back.
    @MainActor
    func replaceCurrentSelection(with items: [(Data, NSPasteboard.PasteboardType)]) {
        replaceCurrentSelection(paste: { PasteboardTextInserter.replaceCurrentSelection(withItems: items) })
    }

    @MainActor
    private func replaceCurrentSelection(paste: @escaping @MainActor () -> Void) {
        let sourcePID = lastReplacementSourcePID
        lastReplacementSourcePID = nil

        let performPaste = paste

        if let pid = sourcePID, let runningApp = NSRunningApplication(processIdentifier: pid) {
            // Always reactivate source — even if frontmost == source — because
            // some apps (notably Electron-based ones) drop their text view's
            // selection when their window briefly resigned key while the panel
            // was up.
            runningApp.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                MainActor.assumeIsolated { performPaste() }
            }
        } else {
            performPaste()
        }
    }

}
