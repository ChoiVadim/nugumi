import AppKit

/// `gizmate.pointer` and `gizmate.keys`: where the pointer is, and the clicks
/// and keys of every app, heard through global monitors (Accessibility). A
/// monitor runs only while some page listens, and stops at the first event
/// nobody hears.
enum PointerComponent: WebGizmoComponent {
    static let namespace = "pointer"

    static let js = """
        pointer: {
          position: () => post('pointer.position'),
          on: (fn) => { sub('pointer', fn); post('pointer.listen').catch(() => {}); },
        },
    """

    static let docs = """
    // The pointer and the keyboard in every app (Accessibility). Points from the top-left of the main display
    pointer.position(): Promise<{x, y, screen}>
    pointer.on((event) => void)                   // {type: 'move' | 'down' | 'up' | 'scroll', button: 'left' | 'right' | 'other', x, y, clicks, dx?, dy?};
        // moves come at most 30 a second; clicks on Gizmate's own windows are not heard
    """

    private static var monitor: Any?
    private static var lastMove = Date.distantPast

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "position":
            return point(NSEvent.mouseLocation)
        case "listen":
            guard monitor == nil else { return true }
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .leftMouseDown, .leftMouseUp,
                                                                   .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel]) { event in
                MainActor.assumeIsolated { hear(event) }
            }
            return true
        default:
            throw call.unknown()
        }
    }

    private static func hear(_ event: NSEvent) {
        guard WebGizmos.shared.allInstances.contains(where: { $0.events.contains("pointer") }) else {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
            return
        }
        var out = point(NSEvent.mouseLocation)
        switch event.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged:
            guard Date().timeIntervalSince(lastMove) >= 1.0 / 30 else { return }
            lastMove = Date()
            out["type"] = "move"
        case .scrollWheel:
            out["type"] = "scroll"
            out["dx"] = event.scrollingDeltaX
            out["dy"] = event.scrollingDeltaY
        default:
            out["type"] = [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) ? "down" : "up"
            out["clicks"] = event.clickCount
        }
        out["button"] = [.rightMouseDown, .rightMouseUp, .rightMouseDragged].contains(event.type) ? "right"
            : [.otherMouseDown, .otherMouseUp].contains(event.type) ? "other" : "left"
        WebGizmos.shared.broadcast("pointer", out)
    }

    private static func point(_ location: NSPoint) -> [String: Any] {
        let main = NSScreen.screens.first?.frame.height ?? 0
        return ["x": location.x, "y": main - location.y,
                "screen": NSScreen.screens.firstIndex { $0.frame.contains(location) } ?? 0]
    }
}

enum KeysComponent: WebGizmoComponent {
    static let namespace = "keys"

    static let js = """
        keys: {
          on: (fn) => { sub('keys', fn); post('keys.listen').catch(() => {}); },
          press: (combo, options = {}) => post('keys.press', { combo: String(combo), ...options }),
        },
    """

    static let docs = """
    keys.on((event) => void)                      // every key pressed in another app: {type: 'down', key, code, modifiers: ['cmd' 'shift' 'alt' 'ctrl' 'fn'], repeat},
        // and {type: 'modifiers', modifiers} when a modifier alone goes down or up. key is the character it typed in the
        // layout in use, code the physical key (keyCode: match shortcuts by code). Password fields are never heard.
        // Keystrokes stay in the page: never store or send them anywhere
    keys.press(combo, {times?}?): Promise<true>   // a shortcut or special key in the app they were in: 'cmd+shift+t', 'esc', 'tab',
        // 'up', 'pagedown', 'f5', 'cmd+a'. Letters name the key's place on a US keyboard, so it works in any layout.
        // For text use type; never to click
    """

    private static var monitor: Any?

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "listen":
            guard monitor == nil else { return true }
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
                MainActor.assumeIsolated { hear(event) }
            }
            return true
        case "press":
            let combo = call.string("combo")
            let parts = combo.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let name = parts.last, let code = Keyboard.codes[name] else {
                throw WebGizmo.Problem("keys.press: no key \(combo); write it like 'cmd+shift+t', 'esc' or 'up'")
            }
            var flags = CGEventFlags()
            for modifier in parts.dropLast() {
                guard let flag = Keyboard.modifiers[modifier] else { throw WebGizmo.Problem("keys.press: \(modifier) is not cmd, shift, alt, ctrl or fn") }
                flags.insert(flag)
            }
            guard call.acts("press \(combo) in the front app") else { return true }
            try await Keyboard.bringForward(call.instance)
            for _ in 0..<min(max(call.args["times"] as? Int ?? 1, 1), 100) {
                Keyboard.key(code, flags: flags)
                try await Task.sleep(for: .milliseconds(8))
            }
            return true
        default:
            throw call.unknown()
        }
    }

    private static func hear(_ event: NSEvent) {
        guard WebGizmos.shared.allInstances.contains(where: { $0.events.contains("keys") }) else {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
            return
        }
        let flags = event.modifierFlags
        let modifiers = [(NSEvent.ModifierFlags.command, "cmd"), (.shift, "shift"), (.option, "alt"), (.control, "ctrl"), (.function, "fn")]
            .filter { flags.contains($0.0) }.map(\.1)
        if event.type == .flagsChanged { return WebGizmos.shared.broadcast("keys", ["type": "modifiers", "modifiers": modifiers]) }
        WebGizmos.shared.broadcast("keys", ["type": "down", "key": event.characters ?? "", "code": Int(event.keyCode),
                                            "modifiers": modifiers, "repeat": event.isARepeat])
    }
}

/// Keys sent to the app the person was in (`type`, `keys.press`), each a down and an up from the HID.
@MainActor
enum Keyboard {
    /// The app a press came from, brought back to the front if a gizmo window took it.
    static func bringForward(_ instance: WebGizmoInstance) async throws {
        guard let target = WebGizmoBridge.frontApp(instance) else { throw WebGizmo.Problem("no app to send keys to") }
        instance.hidePanel()
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != target.processIdentifier {
            target.activate()
            try await Task.sleep(for: .milliseconds(250))
        }
    }

    static func key(_ code: CGKeyCode, characters: [UniChar] = [], flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            if !characters.isEmpty { event?.keyboardSetUnicodeString(stringLength: characters.count, unicodeString: characters) }
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    static let modifiers: [String: CGEventFlags] = ["cmd": .maskCommand, "command": .maskCommand, "shift": .maskShift, "alt": .maskAlternate,
                                                    "option": .maskAlternate, "opt": .maskAlternate, "ctrl": .maskControl, "control": .maskControl,
                                                    "fn": .maskSecondaryFn]

    /// Key names to keyCodes: the US layout's places, which shortcuts use whatever the layout in use.
    static let codes: [String: CGKeyCode] = {
        var codes: [String: CGKeyCode] = ["return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "esc": 53, "escape": 53,
                                          "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
                                          "left": 123, "right": 124, "down": 125, "up": 126]
        let row = "asdfhgzxcv\u{0}bqweryt123465=97-80]ou[ip\u{0}lj'k;\\,/nm.\u{0}\u{0}`"
        for (index, character) in row.enumerated() where character != "\u{0}" { codes[String(character)] = CGKeyCode(index) }
        for (index, code) in [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111].enumerated() { codes["f\(index + 1)"] = CGKeyCode(code) }
        return codes
    }()
}
