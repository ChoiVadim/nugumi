import AppKit
import Carbon.HIToolbox

extension GlobalShortcut {
    /// A key as a person or an agent writes it, the way `displayString` shows
    /// it: `"⌃⌥E"`, `"⌥Space"`, `"⌘⌘"` (a double tap), `"Mouse 4"`,
    /// `"3-finger tap"`. Words work too: `"control+option+e"`, `"cmd+shift+F5"`.
    init?(text: String) {
        let glyphs: [String: String] = ["control": "⌃", "ctrl": "⌃", "option": "⌥", "opt": "⌥", "alt": "⌥",
                                        "shift": "⇧", "command": "⌘", "cmd": "⌘"]
        var rest = text.trimmingCharacters(in: .whitespaces)
        if rest.contains("+") {
            let parts = rest.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
            rest = parts.map { glyphs[$0.lowercased()] ?? $0 }.joined()
        }
        let lower = rest.lowercased()
        if lower.hasPrefix("mouse "), let number = UInt32(lower.dropFirst(6)), number >= 1 {
            self.init(mouseButton: number - 1)
            if !isValid { return nil }
            return
        }
        if lower.hasSuffix("-finger tap"), let fingers = UInt32(lower.dropLast(11)) {
            self.init(trackpadTap: fingers)
            if !isValid { return nil }
            return
        }
        let flags: [Character: NSEvent.ModifierFlags] = ["⌃": .control, "⌥": .option, "⇧": .shift, "⌘": .command]
        var modifiers: NSEvent.ModifierFlags = []
        var glyphCount = 0
        while let first = rest.first, let flag = flags[first] {
            modifiers.insert(flag)
            glyphCount += 1
            rest.removeFirst()
        }
        if rest.isEmpty {
            // "⌥⌥": the same modifier twice is a double tap.
            guard glyphCount == 2, Self.singleModifierOptions.contains(modifiers) else { return nil }
            self.init(doubleTapModifier: modifiers)
            return
        }
        guard let keyCode = Self.keyCode(named: rest) else { return nil }
        self.init(keyCode: keyCode, modifiers: modifiers,
                  keyEquivalent: ShortcutKeyFormatter.menuEquivalent(keyCode: keyCode, characters: rest.count == 1 ? rest : nil),
                  keyDisplay: ShortcutKeyFormatter.displayName(keyCode: keyCode, characters: rest.count == 1 ? rest : nil))
        if !isValid { return nil }
    }

    /// The key code for a named key ("Space", "F5", "←") or one character on a US layout.
    private static func keyCode(named name: String) -> UInt32? {
        if let named = ShortcutKeyFormatter.displayNames.first(where: { $0.value.caseInsensitiveCompare(name) == .orderedSame }) {
            return named.key
        }
        let characters: [String: Int] = [
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
            "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
            "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
            "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
            "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
            "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
            "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
            "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
            ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period,
            "/": kVK_ANSI_Slash, "\\": kVK_ANSI_Backslash, "`": kVK_ANSI_Grave,
            "escape": kVK_Escape, "enter": kVK_Return, "backspace": kVK_Delete,
        ]
        return characters[name.lowercased()].map(UInt32.init)
    }
}
