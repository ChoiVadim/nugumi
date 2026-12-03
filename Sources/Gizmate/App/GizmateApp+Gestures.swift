import AppKit
import ApplicationServices

/// The person's ways in: the button that appears over a selection, the ring
/// a shortcut opens at the pointer, a gizmo's global shortcut, and the
/// one-line box a gizmo can ask a question with. Everything they open is a
/// gizmo (`WebGizmos`).
extension GizmateApp {
    /// The button over a fresh selection; pressed, the ring of gizmos.
    @MainActor
    func showTranslateButton(for selectedText: String, near screenPoint: NSPoint) {
        translateButtonController?.close()
        guard selectionDisplayMode != .off else { return }
        let controller = FloatingTranslateButtonController(screenPoint: screenPoint, selectedText: selectedText)
        translateButtonController = controller
        controller.show()
    }

    /// The ring at the pointer, from the quick-menu shortcut. A second press closes it.
    @MainActor
    func toggleQuickMenuRing(at point: NSPoint? = nil) {
        RingDebug.begin("quick menu")
        if point == nil { RingDebug.holdsOpen = false }
        if let quickMenuButton {
            GizmateLog.ring.notice("ring: closing the open ring")
            quickMenuButton.closeMenu()
            return
        }
        // While the recorder is capturing, a mouse-button press is input for the field.
        guard shortcutRecorderWindowController == nil else { return }
        let cursor = point ?? NSEvent.mouseLocation
        let offsetX = 5 + AskGizmateFloatingTargetPresentationPolicy.buttonSize / 2
        let offsetY = AskGizmateFloatingTargetPresentationPolicy.buttonSize / 2 + 5
        let button = FloatingTranslateButtonController(screenPoint: NSPoint(x: cursor.x - offsetX, y: cursor.y + offsetY),
                                                       selectedText: "")
        button.onMenuClosed = { [weak self, weak button] in
            button?.fadeOutAndClose()
            self?.quickMenuButton = nil
        }
        quickMenuButton = button
        RingDebug.mark("hub built")
        button.show()
        RingDebug.mark("hub shown")
        button.openMenu()
    }

    /// A built-in's global shortcut presses the gizmo that is that tool now.
    @MainActor
    func performBuiltIn(_ id: RingActionID) {
        guard let gizmo = WebGizmos.shared.gizmos[WebGizmos.builtInGizmoID(id)] else {
            ToastHUD.shared.show(text: "No \(WebGizmos.builtInGizmoID(id)) gizmo in ~/Gizmos")
            return
        }
        WebGizmos.shared.press(gizmo)
    }

    /// `gizmate.ask`: one line typed into a capsule at the pointer; nil when dismissed.
    @MainActor
    func askAtPointer(_ placeholder: String) async -> String? {
        toolPromptController?.close()
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            var resumed = false
            let finish: (String?) -> Void = { value in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: value)
            }
            let controller = AskPromptController(
                near: NSEvent.mouseLocation,
                placeholder: placeholder,
                onSubmit: { [weak self] typed in
                    // Answered before the capsule closes: `close()` runs `onClose`
                    // synchronously, and the other order would resume with nil.
                    finish(typed)
                    self?.toolPromptController?.close()
                },
                onClose: { [weak self] in
                    self?.toolPromptController = nil
                    // The capsule holds focus, and a paste has to reach the app the person came from.
                    SelfActivationGuard.relinquish()
                    finish(nil)
                }
            )
            toolPromptController = controller
            controller.show()
        }
    }

    /// The title of `pid`'s focused window, which names the open chat in KakaoTalk.
    @MainActor
    func focusedWindowTitle(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success
        else { return nil }
        return title as? String
    }
}
