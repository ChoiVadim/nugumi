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
          scroll: (dy, dx = 0) => post('pointer.scroll', { dy, dx }),
          move: (x, y) => post('pointer.move', { x, y }),
          scrollDirection: (options = {}) => post('pointer.scrollDirection', options),
          on: (fn) => { sub('pointer', fn); post('pointer.listen').catch(() => {}); },
        },
    """

    static let docs = """
    // The pointer and the keyboard in every app (Accessibility). Points from the top-left of the main display
    pointer.position(): Promise<{x, y, screen}>
    pointer.scroll(dy, dx?)                       // scrolls what is under the pointer by points, as a trackpad would: dy > 0 goes down the page
    pointer.move(x, y)                            // puts the pointer there, in the same points as position: to keep it off an edge, say
    pointer.scrollDirection({mouse?: 'reversed' | 'as is', trackpad?: 'reversed' | 'as is'})   // turns one device's scrolling around,
        // on top of System Settings' one switch (a wheel mouse one way, the trackpad the other); 'as is' for both stops it. Until Gizmate quits
    pointer.on((event) => void)                   // {type: 'move' | 'down' | 'up' | 'scroll', button: 'left' | 'right' | 'other', x, y, clicks, dx?, dy?};
        // moves come at most 30 a second; clicks on Gizmate's own windows are not heard
    """

    private static var monitor: Any?
    private static var lastMove = Date.distantPast

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "position":
            return point(NSEvent.mouseLocation)
        case "scrollDirection":
            guard call.acts("change the scroll direction") else { return true }
            try ScrollFlip.set(mouse: call.string("mouse") == "reversed", trackpad: call.string("trackpad") == "reversed")
            return true
        case "move":
            guard let x = call.number("x"), let y = call.number("y") else { throw WebGizmo.Problem("pointer.move: x and y") }
            guard call.acts("move the pointer") else { return true }
            CGWarpMouseCursorPosition(CGPoint(x: x, y: y))
            // A warp leaves the cursor detached from the mouse for a moment; this joins them again at once.
            CGAssociateMouseAndMouseCursorPosition(1)
            return true
        case "scroll":
            guard call.acts("scroll what is under the pointer") else { return true }
            let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                wheel1: Int32(-(call.number("dy") ?? 0)), wheel2: Int32(-(call.number("dx") ?? 0)), wheel3: 0)
            event?.post(tap: .cghidEventTap)
            return true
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
          block: (seconds) => post('keys.block', { seconds }),
          unblock: () => post('keys.unblock'),
          modifiers: () => post('keys.modifiers'),
          hold: (combo, options, fn) => {
            if (typeof options === 'function') { fn = options; options = {} }
            const rule = 'h' + Math.random().toString(36).slice(2);
            listeners['hold:' + rule] = [async (e) => {
              let allow = true;
              try { allow = (await fn(e)) !== false } catch (err) { console.error('keys.hold: ' + (err.message || err)) }
              post('keys.release', { id: e.id, allow });
            }];
            return post('keys.hold', { rule, combo: String(combo), apps: options.apps || [], timeout: options.timeout || 3 })
              .then(() => () => post('keys.unhold', { rule }));
          },
        },
    """

    static let docs = """
    keys.on((event) => void)                      // every key pressed in another app: {type: 'down', key, code, modifiers: ['cmd' 'shift' 'alt' 'ctrl' 'fn'], repeat},
        // and {type: 'modifiers', modifiers} when a modifier alone goes down or up. key is the character it typed in the
        // layout in use, code the physical key's keyCode number, the same in every layout (9 is V: ⌘V is code 9
        // with 'cmd'); match shortcuts by code. Password fields are never heard.
        // Keystrokes stay in the page: never store or send them anywhere
    keys.hold(combo, {apps?: [bundleID], timeout?: 3}?, (event) => boolean | Promise<boolean>): Promise<stop()>   // holds that key back
        // in those apps until fn answers: true (or nothing) lets it through, false drops it. A message checked before Return sends it.
        // With no answer in timeout seconds the key goes anyway. event: {app, code}. Lives as long as the page
    keys.press(combo, {times?}?): Promise<true>   // a shortcut or special key in the app they were in: 'cmd+shift+t', 'esc', 'tab',
        // 'up', 'pagedown', 'f5', 'cmd+a'. Letters name the key's place on a US keyboard, so it works in any layout.
        // For text use type; never to click
    keys.block(seconds); keys.unblock()           // the keyboard, trackpad and mouse do nothing for that long (at most 60 s), to wipe them
    keys.modifiers(): Promise<string[]>           // the modifier keys held right now: ['alt'] when a ring press came with Option held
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
        case "block":
            let seconds = min(max(call.number("seconds") ?? 10, 1), 60)
            guard call.acts("block the keyboard and pointer for \(Int(seconds)) s") else { return true }
            try InputBlock.start(seconds: seconds)
            return ["until": (Date().timeIntervalSince1970 + seconds) * 1000]
        case "unblock":
            InputBlock.stop()
            return true
        case "modifiers":
            return names(NSEvent.modifierFlags)
        case "hold":
            let combo = call.string("combo")
            let parts = combo.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let name = parts.last, let code = Keyboard.codes[name] else { throw WebGizmo.Problem("keys.hold: no key \(combo)") }
            var flags = CGEventFlags()
            for modifier in parts.dropLast() {
                guard let flag = Keyboard.modifiers[modifier] else { throw WebGizmo.Problem("keys.hold: \(modifier) is not cmd, shift, alt or ctrl") }
                flags.insert(flag)
            }
            guard call.acts("hold \(combo) back") else { return true }
            try KeyHold.add(KeyHold.Rule(id: call.string("rule"), code: code, flags: flags, apps: call.args["apps"] as? [String] ?? [],
                                         timeout: min(max(call.number("timeout") ?? 3, 0.5), 10), instance: call.instance))
            return true
        case "unhold":
            KeyHold.remove(call.string("rule"))
            return true
        case "release":
            KeyHold.release(call.string("id"), allow: call.bool("allow") != false)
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

    private static func names(_ flags: NSEvent.ModifierFlags) -> [String] {
        [(NSEvent.ModifierFlags.command, "cmd"), (.shift, "shift"), (.option, "alt"), (.control, "ctrl"), (.function, "fn")]
            .filter { flags.contains($0.0) }.map(\.1)
    }

    private static func hear(_ event: NSEvent) {
        guard WebGizmos.shared.allInstances.contains(where: { $0.events.contains("keys") }) else {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
            return
        }
        let modifiers = names(event.modifierFlags)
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

/// `keys.block`: an event tap that swallows every key, click, scroll and move until its timer ends.
/// The timer is the only way out by hand (the keyboard is what it blocks), so it never outlasts 60 s.
@MainActor
enum InputBlock {
    private static var tap: CFMachPort?
    private static var source: CFRunLoopSource?
    private static var timer: Timer?

    static func start(seconds: Double) throws {
        stop()
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp, .mouseMoved, .leftMouseDragged, .rightMouseDragged, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, _ in
            // macOS turns a slow tap off; letting events through then is the safe side.
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { return Unmanaged.passUnretained(event) }
            return nil
        }
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: callback, userInfo: nil) else {
            throw WebGizmo.Problem("keys.block: macOS refused the event tap; Gizmate needs Accessibility")
        }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated { stop() } }
    }

    static func stop() {
        timer?.invalidate()
        timer = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }
}
