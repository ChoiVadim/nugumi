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
        },
    """

    static let docs = """
    keys.on((event) => void)                      // every key pressed in another app: {key, code, modifiers: ['cmd' 'shift' 'alt' 'ctrl' 'fn'], repeat};
        // key is the character it typed in the layout in use, code the physical key (keyCode: match shortcuts by code).
        // Password fields are never heard. Keystrokes stay in the page: never store or send them anywhere
    """

    private static var monitor: Any?

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "listen":
            guard monitor == nil else { return true }
            monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
                MainActor.assumeIsolated { hear(event) }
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
        WebGizmos.shared.broadcast("keys", ["key": event.characters ?? "", "code": Int(event.keyCode),
                                            "modifiers": modifiers, "repeat": event.isARepeat])
    }
}
