import AppKit

/// `pointer.scrollDirection`: the mouse wheel and the trackpad each scroll the
/// way the person wants, which macOS's one "natural scrolling" switch cannot do.
/// An event tap turns the deltas of the device it was asked for around.
@MainActor
enum ScrollFlip {
    nonisolated(unsafe) static var mouse = false
    nonisolated(unsafe) static var trackpad = false
    nonisolated(unsafe) private static var tap: CFMachPort?

    static func set(mouse: Bool, trackpad: Bool) throws {
        self.mouse = mouse
        self.trackpad = trackpad
        guard mouse || trackpad else { return stop() }
        guard tap == nil else { return }
        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = ScrollFlip.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            // A trackpad and a Magic Mouse scroll continuously; a wheel moves in lines.
            let continuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
            guard type == .scrollWheel, continuous ? ScrollFlip.trackpad : ScrollFlip.mouse else { return Unmanaged.passUnretained(event) }
            for field in [CGEventField.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2] {
                event.setIntegerValueField(field, value: -event.getIntegerValueField(field))
            }
            for field in [CGEventField.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2] {
                event.setDoubleValueField(field, value: -event.getDoubleValueField(field))
            }
            return Unmanaged.passUnretained(event)
        }
        guard let made = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: 1 << CGEventType.scrollWheel.rawValue, callback: callback, userInfo: nil) else {
            throw WebGizmo.Problem("pointer.scrollDirection: macOS refused the event tap; Gizmate needs Accessibility")
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, made, 0), .commonModes)
        CGEvent.tapEnable(tap: made, enable: true)
        tap = made
    }

    static func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        tap = nil
    }
}

/// `keys.hold`: a key held back in the apps named until the gizmo that asked
/// says it may go (a message checked before Return sends it). The page
/// answers through `keys.release`; with no answer in time the key goes anyway,
/// so a broken page never eats the person's Return.
@MainActor
enum KeyHold {
    struct Rule {
        let id: String
        let code: CGKeyCode
        let flags: CGEventFlags
        let apps: [String]
        let timeout: Double
        weak var instance: WebGizmoInstance?
    }

    private static var rules: [Rule] = []
    private static var held: [String: (event: CGEvent, timer: Timer)] = [:]
    nonisolated(unsafe) private static var tap: CFMachPort?
    /// Marks the events let go again, so the tap lets them pass.
    nonisolated static let mark: Int64 = 0x67_69_7A_6D

    private static let relevant: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]

    static func add(_ rule: Rule) throws {
        rules.removeAll { $0.id == rule.id || $0.instance == nil }
        rules.append(rule)
        guard tap == nil else { return }
        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = KeyHold.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            guard type == .keyDown, event.getIntegerValueField(.eventSourceUserData) != KeyHold.mark else { return Unmanaged.passUnretained(event) }
            let held = MainActor.assumeIsolated { KeyHold.hold(event) }
            return held ? nil : Unmanaged.passUnretained(event)
        }
        guard let made = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: 1 << CGEventType.keyDown.rawValue, callback: callback, userInfo: nil) else {
            throw WebGizmo.Problem("keys.hold: macOS refused the event tap; Gizmate needs Accessibility")
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, made, 0), .commonModes)
        CGEvent.tapEnable(tap: made, enable: true)
        tap = made
    }

    static func remove(_ id: String) { rules.removeAll { $0.id == id || $0.instance == nil } }
    /// A reload keeps its instance, so the old page's rules would stay live for a page that is gone.
    static func remove(for instance: WebGizmoInstance) { rules.removeAll { $0.instance === instance || $0.instance == nil } }

    private static func hold(_ event: CGEvent) -> Bool {
        let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        guard let rule = rules.first(where: { rule in
            rule.instance != nil && rule.code == code && event.flags.intersection(relevant) == rule.flags
                && (rule.apps.isEmpty || rule.apps.contains(front))
        }), let copy = event.copy() else { return false }
        let id = UUID().uuidString
        let timer = Timer.scheduledTimer(withTimeInterval: rule.timeout, repeats: false) { _ in
            MainActor.assumeIsolated { release(id, allow: true) }
        }
        held[id] = (copy, timer)
        rule.instance?.emit("hold:\(rule.id)", ["id": id, "app": front, "code": Int(code)])
        return true
    }

    /// Lets a held key go on to the app, or drops it.
    static func release(_ id: String, allow: Bool) {
        guard let (event, timer) = held.removeValue(forKey: id) else { return }
        timer.invalidate()
        guard allow else { return }
        event.setIntegerValueField(.eventSourceUserData, value: mark)
        event.post(tap: .cgSessionEventTap)
        if let up = event.copy() {
            up.type = .keyUp
            up.post(tap: .cgSessionEventTap)
        }
    }
}
