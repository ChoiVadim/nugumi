import AppKit
import Carbon.HIToolbox

/// What a keystroke means to the composer, decided from the modifiers and the
/// physical key alone.
///
/// Separate from the monitor that acts on it because the acting half needs a
/// key window, a first responder and a pasteboard, and the deciding half is
/// where the mistakes live: an exact modifier match rather than `.contains`,
/// so ⇧⌘Return keeps whatever it means elsewhere instead of quietly becoming
/// a line break here.
enum HomeComposerKey {
    case newline
    case pastePicture
    case passThrough

    static func of(_ event: NSEvent) -> Self {
        of(modifiers: event.modifierFlags, keyCode: Int(event.keyCode))
    }

    /// The physical key, not the letter printed on it.
    /// `charactersIgnoringModifiers` ignores the modifiers and not the layout,
    /// so with a Russian layout active ⌘V arrives as "м" and with a Korean one
    /// as a jamo — and this watcher, keyed to "v", did nothing at all for
    /// anyone not typing in English.
    static func of(modifiers: NSEvent.ModifierFlags, keyCode: Int) -> Self {
        // The four keys a person presses on purpose, and not
        // `deviceIndependentFlagsMask` — that mask also carries `capsLock`,
        // `numericPad` and `function`, none of which anyone means as part of a
        // chord. Comparing against the whole mask is why ⌘V quietly stopped
        // taking pictures with caps lock left on.
        switch modifiers.intersection([.command, .control, .option, .shift]) {
        case .command where keyCode == kVK_ANSI_V: return .pastePicture
        case .shift where keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter: return .newline
        default: return .passThrough
        }
    }
}
