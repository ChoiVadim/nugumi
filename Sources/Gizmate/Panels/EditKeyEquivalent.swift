import AppKit
import Carbon.HIToolbox

/// ⌘A, ⌘C, ⌘V and ⌘X for windows the menu bar does not serve.
///
/// A `.nonactivatingPanel` is key without the app being active, so the Edit
/// menu's key equivalents never reach it; a transparent-titlebar window
/// swallows them before a SwiftUI text field sees them. Either way the window
/// has to route them down its own responder chain. Six windows each carried a
/// copy of this, all matching `charactersIgnoringModifiers`, which is the
/// letter the current layout prints: under a Russian or Korean layout ⌘V
/// arrives as "м" and every one of them silently did nothing. Key codes name
/// the physical key, whatever it is labelled.
enum EditKeyEquivalent {
    /// The edit action a ⌘-key press stands for, or nil for any other key.
    static func selector(for event: NSEvent) -> Selector? {
        guard event.type == .keyDown,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
        else { return nil }
        switch Int(event.keyCode) {
        case kVK_ANSI_A: return #selector(NSText.selectAll(_:))
        case kVK_ANSI_C: return #selector(NSText.copy(_:))
        case kVK_ANSI_V: return #selector(NSText.paste(_:))
        case kVK_ANSI_X: return #selector(NSText.cut(_:))
        default: return nil
        }
    }

    /// Hands the press to the window's responder chain. True when a responder
    /// took it; false for any other key, or when nothing in the chain edits
    /// text, so the caller falls through to whatever it did before.
    static func perform(_ event: NSEvent, in window: NSWindow?) -> Bool {
        guard let window, let selector = selector(for: event) else { return false }
        return window.firstResponder?.tryToPerform(selector, with: window) ?? false
    }
}
