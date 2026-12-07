import AppKit
import ApplicationServices

/// The one undocumented call every window manager on the Mac uses: the
/// CGWindowID behind an Accessibility window, so a window keeps one id.
@_silgen_name("_AXUIElementGetWindow")
private func axWindowID(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

/// `gizmate.windows`: every app's windows, moved, sized, snapped and focused
/// through Accessibility. Points from the top-left of the main display, the
/// way Accessibility measures them.
enum WindowsComponent: WebGizmoComponent {
    static let namespace = "windows"

    static let js = """
        windows: {
          list: (options = {}) => post('windows.list', options),
          front: () => post('windows.front'),
          screens: () => post('windows.screens'),
          focus: (id) => post('windows.focus', { id }),
          setFrame: (id, frame) => post('windows.setFrame', { id, ...frame }),
          snap: (id, layout) => post('windows.snap', { id, layout }),
          minimize: (id) => post('windows.minimize', { id }),
          close: (id) => post('windows.close', { id }),
          on: (fn) => { sub('windows', fn); post('windows.listen').catch(() => {}); },
        },
    """

    static let docs = """
    // Windows (Accessibility). Points from the top-left of the main display; id is the window's number.
    windows.list({app?: bundleID, minimized?: bool}?): Promise<{id, title, app, bundleID, pid, x, y, width, height, minimized, screen, kind, resizable}[]>
        // front to back; kind: 'standard' or 'dialog' (an alert, a sheet, a settings panel); resizable: false for a fixed size
    windows.front(): Promise<window | null>       // the person's front window, never Gizmate's
    windows.screens(): Promise<{id, name, x, y, width, height, visible: {x, y, width, height}, scale, main, notch?: {x, y, width, height}}[]>
        // notch: the camera housing on a screen that has one, in the same points
    windows.focus(id); windows.minimize(id); windows.close(id)
    windows.on((event) => void)                   // every app's windows: {type: 'focused' | 'moved' | 'resized' | 'created' | 'closed'
        // | 'minimized' | 'restored', window}; focused also when another app comes to the front; moved and resized
        // at most 30 a second; a closed window is described as it last was
    windows.setFrame(id | 'front', {x?, y?, width?, height?})
    windows.snap(id | 'front', layout)            // 'left' 'right' 'top' 'bottom' (halves), 'left-third' 'center-third' 'right-third',
        // 'left-two-thirds' 'right-two-thirds', 'top-left' 'top-right' 'bottom-left' 'bottom-right', 'maximize', 'center',
        // 'next-screen', 'previous-screen', 'restore' (where it was before it was snapped; a run of snaps undoes at once)
    """

    /// Where a window was before it was snapped, and where the last snap put it,
    /// so `restore` undoes a run of snaps (left, then right, then full) at once.
    private static var before: [CGWindowID: (original: CGRect, snapped: CGRect)] = [:]

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        guard call.app.accessibilityIsTrusted() else {
            throw WebGizmo.Problem("windows: Gizmate needs Accessibility (System Settings › Privacy & Security › Accessibility)")
        }
        switch call.name {
        case "list":
            let wanted = call.args["app"] as? String
            let all = await Task.detached { allWindows() }.value
            return all.filter { wanted == nil || $0.bundleID == wanted }
                .filter { call.bool("minimized") ?? true || !$0.minimized }
                .map(\.json)
        case "front":
            return frontWindow(call.instance)?.json ?? NSNull()
        case "screens":
            return NSScreen.screens.enumerated().map { index, screen in screenJSON(screen, index: index) }
        case "listen":
            WindowWatcher.start()
            return true
        default:
            break
        }
        let window = try resolve(call)
        switch call.name {
        case "focus":
            AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(window.element, kAXMainAttribute as CFString, kCFBooleanTrue)
            NSRunningApplication(processIdentifier: window.pid)?.activate()
            return true
        case "minimize":
            guard call.acts("minimize \(window.title)") else { return true }
            return AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success
        case "close":
            guard call.acts("close \(window.title)") else { return true }
            guard let button = copy(window.element, kAXCloseButtonAttribute) else { throw WebGizmo.Problem("windows.close: this window has no close button") }
            return AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString) == .success
        case "setFrame":
            var frame = window.frame
            if let x = call.number("x") { frame.origin.x = x }
            if let y = call.number("y") { frame.origin.y = y }
            if let w = call.number("width") { frame.size.width = w }
            if let h = call.number("height") { frame.size.height = h }
            guard call.acts("move \(window.title) to \(frame)") else { return true }
            return move(window, to: frame).json
        case "snap":
            let layout = call.string("layout")
            guard call.acts("snap \(window.title) \(layout)") else { return true }
            if layout == "restore" {
                guard let previous = before[window.id] else { throw WebGizmo.Problem("windows.snap: nothing to restore for this window") }
                before[window.id] = nil
                return move(window, to: previous.original).json
            }
            let target = try snapFrame(layout, for: window)
            // Moved by hand since the last snap: that is the new place to come back to.
            let kept = before[window.id].flatMap { near($0.snapped, window.frame) ? $0.original : nil }
            let moved = move(window, to: target)
            before[window.id] = (kept ?? window.frame, moved.frame)
            return moved.json
        default:
            throw call.unknown()
        }
    }

    // MARK: - Windows

    struct Window {
        let id: CGWindowID
        let element: AXUIElement
        let pid: pid_t
        let app: String
        let bundleID: String
        let title: String
        let frame: CGRect
        let minimized: Bool
        /// A dialog (a sheet, an alert, a settings panel) rather than a document window; one whose size is fixed.
        var dialog = false
        var resizable = true

        @MainActor var json: [String: Any] {
            ["id": Int(id), "title": title, "app": app, "bundleID": bundleID, "pid": Int(pid),
             "x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height,
             "minimized": minimized, "screen": WindowsComponent.screenIndex(containing: frame),
             "kind": dialog ? "dialog" : "standard", "resizable": resizable]
        }
    }

    private static func copy(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    nonisolated static func settable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success && settable.boolValue
    }

    static func window(_ element: AXUIElement, app: NSRunningApplication) -> Window? {
        guard copy(element, kAXRoleAttribute) as? String == kAXWindowRole as String else { return nil }
        let subrole = copy(element, kAXSubroleAttribute) as? String
        guard subrole == nil || subrole == kAXStandardWindowSubrole as String || subrole == kAXDialogSubrole as String else { return nil }
        var id: CGWindowID = 0
        guard axWindowID(element, &id) == .success, id != 0 else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        if let value = copy(element, kAXPositionAttribute) { AXValueGetValue(value as! AXValue, .cgPoint, &origin) }
        if let value = copy(element, kAXSizeAttribute) { AXValueGetValue(value as! AXValue, .cgSize, &size) }
        var window = Window(id: id, element: element, pid: app.processIdentifier, app: app.localizedName ?? "",
                            bundleID: app.bundleIdentifier ?? "", title: copy(element, kAXTitleAttribute) as? String ?? "",
                            frame: CGRect(origin: origin, size: size), minimized: copy(element, kAXMinimizedAttribute) as? Bool ?? false)
        window.dialog = subrole == kAXDialogSubrole as String
        window.resizable = settable(element, kAXSizeAttribute)
        return window
    }

    static func windows(of app: NSRunningApplication) -> [Window] {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        // An app that does not answer costs a quarter second, not the default six.
        AXUIElementSetMessagingTimeout(element, 0.25)
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
              let elements = value as? [AXUIElement] else { return [] }
        return elements.compactMap { window($0, app: app) }
    }

    /// Every regular app's windows, front to back as the window server stacks them.
    nonisolated static func allWindows() -> [Window] {
        let me = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != me }
        var found: [Window] = []
        for app in apps {
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.25)
            var value: AnyObject?
            guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
                  let elements = value as? [AXUIElement] else { continue }
            for el in elements {
                var id: CGWindowID = 0
                guard axWindowID(el, &id) == .success, id != 0 else { continue }
                var role: AnyObject?, subrole: AnyObject?, title: AnyObject?, pos: AnyObject?, size: AnyObject?, min: AnyObject?
                AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &role)
                guard role as? String == kAXWindowRole as String else { continue }
                AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &subrole)
                let sub = subrole as? String
                guard sub == nil || sub == kAXStandardWindowSubrole as String || sub == kAXDialogSubrole as String else { continue }
                AXUIElementCopyAttributeValue(el, kAXTitleAttribute as CFString, &title)
                AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &pos)
                AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &size)
                AXUIElementCopyAttributeValue(el, kAXMinimizedAttribute as CFString, &min)
                var origin = CGPoint.zero, extent = CGSize.zero
                if let pos { AXValueGetValue(pos as! AXValue, .cgPoint, &origin) }
                if let size { AXValueGetValue(size as! AXValue, .cgSize, &extent) }
                var window = Window(id: id, element: el, pid: app.processIdentifier, app: app.localizedName ?? "",
                                    bundleID: app.bundleIdentifier ?? "", title: title as? String ?? "",
                                    frame: CGRect(origin: origin, size: extent), minimized: min as? Bool ?? false)
                window.dialog = sub == kAXDialogSubrole as String
                window.resizable = settable(el, kAXSizeAttribute)
                found.append(window)
            }
        }
        let stack = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
            .compactMap { $0[kCGWindowNumber as String] as? CGWindowID }
        let order = Dictionary(stack.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return found.sorted { (order[$0.id] ?? .max) < (order[$1.id] ?? .max) }
    }

    /// The person's front window: the app a press came from, else the one in front.
    static func frontWindow(_ instance: WebGizmoInstance) -> Window? {
        guard let app = WebGizmoBridge.frontApp(instance) else { return nil }
        return focusedWindow(of: app)
    }

    static func focusedWindow(of app: NSRunningApplication) -> Window? {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.5)
        guard let focused = copy(element, kAXFocusedWindowAttribute) else { return windows(of: app).first }
        return window(focused as! AXUIElement, app: app)
    }

    private static func resolve(_ call: WebGizmoCall) throws -> Window {
        let id = call.args["id"]
        if id == nil || id as? String == "front" {
            guard let front = frontWindow(call.instance) else { throw WebGizmo.Problem("windows: there is no front window") }
            return front
        }
        guard let number = (id as? NSNumber)?.uint32Value,
              let found = allWindows().first(where: { $0.id == number }) else {
            throw WebGizmo.Problem("windows: no window \(String(describing: id)); take ids from windows.list()")
        }
        return found
    }

    private static func near(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }

    /// Size, then place, then size again: a window moving to a smaller screen
    /// refuses a size that does not fit where it still is.
    private static func move(_ window: Window, to frame: CGRect) -> Window {
        var size = frame.size, origin = frame.origin
        let sizeValue = AXValueCreate(.cgSize, &size)!, originValue = AXValueCreate(.cgPoint, &origin)!
        AXUIElementSetAttributeValue(window.element, kAXSizeAttribute as CFString, sizeValue)
        AXUIElementSetAttributeValue(window.element, kAXPositionAttribute as CFString, originValue)
        AXUIElementSetAttributeValue(window.element, kAXSizeAttribute as CFString, sizeValue)
        return self.window(window.element, app: NSRunningApplication(processIdentifier: window.pid) ?? .current) ?? window
    }

    // MARK: - Screens and layouts

    /// AppKit's bottom-left frame, as Accessibility's top-left one.
    static func flipped(_ rect: CGRect) -> CGRect {
        let mainHeight = NSScreen.screens.first?.frame.height ?? rect.height
        return CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func screenJSON(_ screen: NSScreen, index: Int) -> [String: Any] {
        let frame = flipped(screen.frame), visible = flipped(screen.visibleFrame)
        var out: [String: Any] = ["id": index, "name": screen.localizedName, "x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height,
                                  "visible": ["x": visible.minX, "y": visible.minY, "width": visible.width, "height": visible.height],
                                  "scale": screen.backingScaleFactor, "main": index == 0]
        // The notch is what the menu bar's two unobscured corners leave between them.
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            out["notch"] = ["x": frame.minX + left.width, "y": frame.minY, "width": frame.width - left.width - right.width,
                            "height": screen.safeAreaInsets.top]
        }
        return out
    }

    static func screenIndex(containing frame: CGRect) -> Int {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.firstIndex { flipped($0.frame).contains(center) } ?? 0
    }

    private static func snapFrame(_ layout: String, for window: Window) throws -> CGRect {
        let screens = NSScreen.screens
        let index = screenIndex(containing: window.frame)
        if layout == "next-screen" || layout == "previous-screen" {
            guard screens.count > 1 else { return window.frame }
            let from = flipped(screens[index].visibleFrame)
            let to = flipped(screens[(index + (layout == "next-screen" ? 1 : screens.count - 1)) % screens.count].visibleFrame)
            // Same place, in proportion, on the other screen.
            let fx = (window.frame.minX - from.minX) / from.width, fy = (window.frame.minY - from.minY) / from.height
            let fw = min(1, window.frame.width / from.width), fh = min(1, window.frame.height / from.height)
            return CGRect(x: to.minX + fx * to.width, y: to.minY + fy * to.height, width: fw * to.width, height: fh * to.height)
        }
        let v = flipped(screens[index].visibleFrame)
        let (w, h) = (v.width, v.height)
        let cells: [String: (CGFloat, CGFloat, CGFloat, CGFloat)] = [
            "left": (0, 0, 0.5, 1), "right": (0.5, 0, 0.5, 1), "top": (0, 0, 1, 0.5), "bottom": (0, 0.5, 1, 0.5),
            "left-third": (0, 0, 1 / 3, 1), "center-third": (1 / 3, 0, 1 / 3, 1), "right-third": (2 / 3, 0, 1 / 3, 1),
            "left-two-thirds": (0, 0, 2 / 3, 1), "right-two-thirds": (1 / 3, 0, 2 / 3, 1),
            "top-left": (0, 0, 0.5, 0.5), "top-right": (0.5, 0, 0.5, 0.5), "bottom-left": (0, 0.5, 0.5, 0.5), "bottom-right": (0.5, 0.5, 0.5, 0.5),
            "maximize": (0, 0, 1, 1),
        ]
        if layout == "center" {
            let size = CGSize(width: min(window.frame.width, w), height: min(window.frame.height, h))
            return CGRect(x: v.midX - size.width / 2, y: v.midY - size.height / 2, width: size.width, height: size.height)
        }
        guard let (x, y, fw, fh) = cells[layout] else {
            throw WebGizmo.Problem("windows.snap: no layout \"\(layout)\"; README.md lists them")
        }
        return CGRect(x: v.minX + x * w, y: v.minY + y * h, width: fw * w, height: fh * h).integral
    }
}

/// `windows.on`: every app's windows gaining focus, moving, resizing, opening, closing, going to the
/// Dock and back, through an AXObserver per app (Accessibility). A window's close is heard on the
/// window itself, so each one known is watched for it. It all stops at the first event nobody hears.
@MainActor
enum WindowWatcher {
    private static var observers: [pid_t: AXObserver] = [:]
    private static var workspace: [Any] = []
    /// Windows watched for closing, with what they were, since a closed window can no longer say.
    private static var known: [(element: AXUIElement, json: [String: Any])] = []
    private static var lastMove = Date.distantPast

    static func start() {
        guard workspace.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        workspace = [
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
                MainActor.assumeIsolated {
                    guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.processIdentifier != ownPID else { return }
                    follow(app)
                    if let window = WindowsComponent.focusedWindow(of: app) { send("focused", window.json) }
                    else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { WindowsComponent.focusedWindow(of: app).map { send("focused", $0.json) } } }
                }
            },
            center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { note in
                MainActor.assumeIsolated { (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication).map { follow($0) } }
            },
            center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { note in
                MainActor.assumeIsolated { (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication).map { unfollow($0.processIdentifier) } }
            },
        ]
        // The front app now; the rest one per run-loop turn (~20 ms each), so the main thread never stalls on them all.
        if let front = NSWorkspace.shared.frontmostApplication { follow(front) }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            DispatchQueue.main.async { if !workspace.isEmpty { follow(app) } }
        }
    }

    private static var ownPID: pid_t { ProcessInfo.processInfo.processIdentifier }

    private static func stop() {
        workspace.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspace = []
        observers.keys.forEach(unfollow)
        known = []
    }

    private static func unfollow(_ pid: pid_t) {
        if let observer = observers.removeValue(forKey: pid) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        known.removeAll { element in var owner: pid_t = 0; AXUIElementGetPid(element.element, &owner); return owner == pid }
    }

    /// An app that has only just launched answers Accessibility a moment later: it is tried again,
    /// every half second for a few seconds, until it takes.
    private static func follow(_ app: NSRunningApplication, attempt: Int = 0) {
        let pid = app.processIdentifier
        guard observers[pid] == nil, pid != ownPID, app.activationPolicy == .regular else { return }
        var created: AXObserver?
        let callback: AXObserverCallback = { _, element, notification, _ in
            MainActor.assumeIsolated { WindowWatcher.heard(notification as String, element) }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.3)
        let added = [kAXFocusedWindowChangedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification, kAXWindowCreatedNotification,
                     kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification]
            .map { AXObserverAddNotification(created, root, $0 as CFString, nil) }
        guard added.contains(.success) else {
            if attempt < 8 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if !workspace.isEmpty { follow(app, attempt: attempt + 1) } } }
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        observers[pid] = created
        WindowsComponent.windows(of: app).forEach { watchClose($0.element, $0.json) }
    }

    private static func watchClose(_ element: AXUIElement, _ json: [String: Any]) {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        guard let observer = observers[pid], !known.contains(where: { CFEqual($0.element, element) }) else { return }
        AXObserverAddNotification(observer, element, kAXUIElementDestroyedNotification as CFString, nil)
        known.append((element, json))
    }

    private static func heard(_ notification: String, _ element: AXUIElement) {
        if notification == kAXUIElementDestroyedNotification {
            guard let index = known.firstIndex(where: { CFEqual($0.element, element) }) else { return }
            let json = known.remove(at: index).json
            return send("closed", json)
        }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        guard let app = NSRunningApplication(processIdentifier: pid), let window = WindowsComponent.window(element, app: app) else { return }
        let type = [kAXFocusedWindowChangedNotification: "focused", kAXWindowMovedNotification: "moved", kAXWindowResizedNotification: "resized",
                    kAXWindowCreatedNotification: "created", kAXWindowMiniaturizedNotification: "minimized",
                    kAXWindowDeminiaturizedNotification: "restored"][notification] ?? notification
        if type == "moved" || type == "resized" {
            guard Date().timeIntervalSince(lastMove) >= 1.0 / 30 else { return }
            lastMove = Date()
        }
        if type == "created" { watchClose(element, window.json) }
        if let index = known.firstIndex(where: { CFEqual($0.element, element) }) { known[index].json = window.json }
        send(type, window.json)
    }

    private static func send(_ type: String, _ window: [String: Any]) {
        guard WebGizmos.shared.allInstances.contains(where: { $0.events.contains("windows") }) else { return stop() }
        WebGizmos.shared.broadcast("windows", ["type": type, "window": window])
    }
}
