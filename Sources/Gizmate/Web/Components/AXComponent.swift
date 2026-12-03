import AppKit
import ApplicationServices

/// `gizmate.ax`: another app's controls through Accessibility, by what they
/// are (a button titled Join), never by where they sit on the screen.
enum AXComponent: WebGizmoComponent {
    static let namespace = "ax"

    static let js = """
        ax: {
          find: (query = {}) => post('ax.find', query),
          press: (element) => post('ax.press', { ref: element && element.ref || String(element) }),
          setValue: (element, value) => post('ax.setValue', { ref: element && element.ref || String(element), value: String(value) }),
          focused: () => post('ax.focused'),
        },
    """

    static let docs = """
    // Another app's controls (Accessibility): find them by what they are, then act. Titles are localised: match
    // what the person's app shows, or several spellings. Points from the top-left of the main display
    ax.find({app?: bundleID | pid, window?: id, role?: 'AXButton', title?, limit?}?): Promise<{ref, role, title, description, placeholder, value, enabled, x, y, width, height}[]>
        // the app in front by default, its front window first (window: only that one, an id from windows.list);
        // title matches title, description, placeholder or identifier, any case
    ax.press(element)                             // presses it (AXPress), as a click on it would
    ax.setValue(element, text)                    // replaces a text field's contents
    ax.focused(): Promise<{ref, app, role, value, selectedText} | null>   // the control with the keyboard focus, and its whole text
    """

    // ponytail: refs live in one table, oldest dropped past 2000; a per-page table if pages ever need more.
    private static var elements: [String: AXUIElement] = [:]
    private static var order: [String] = []

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "find":
            let app = try target(call)
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.5)
            let role = call.args["role"] as? String, title = (call.args["title"] as? String)?.lowercased()
            let limit = call.args["limit"] as? Int ?? 50
            // The front window first, then the rest of the app: menus and other windows come later.
            var queue: [AXUIElement] = [copy(root, kAXFocusedWindowAttribute)].compactMap { $0.map { $0 as! AXUIElement } } + children(root)
            if let id = call.args["window"] as? Int {
                guard let window = WindowsComponent.windows(of: app).first(where: { $0.id == CGWindowID(id) }) else {
                    throw WebGizmo.Problem("ax.find: \(app.localizedName ?? "the app") has no window \(id); take ids from windows.list")
                }
                queue = [window.element]
            }
            var found: [[String: Any]] = [], seen = Set<AXUIElement>()
            while !queue.isEmpty, seen.count < 4000, found.count < limit {
                let element = queue.removeFirst()
                guard seen.insert(element).inserted else { continue }
                let words = [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute, kAXPlaceholderValueAttribute].compactMap { (copy(element, $0) as? String)?.lowercased() }
                if role == nil || copy(element, kAXRoleAttribute) as? String == role, title == nil || words.contains(where: { $0.contains(title!) }) {
                    found.append(describe(element))
                }
                queue += children(element)
            }
            return found
        case "press":
            let element = try element(call)
            guard call.acts("press \(call.string("ref"))") else { return true }
            let status = AXUIElementPerformAction(element, kAXPressAction as CFString)
            if status != .success { throw WebGizmo.Problem("ax.press: the app refused (\(status.rawValue)); it may not be pressable") }
            return true
        case "setValue":
            let element = try element(call)
            guard call.acts("set a text field to \(call.string("value").count) characters") else { return true }
            let status = AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, call.string("value") as CFString)
            if status != .success { throw WebGizmo.Problem("ax.setValue: the app refused (\(status.rawValue)); it may not take text") }
            return true
        case "focused":
            guard let app = WebGizmoBridge.frontApp(call.instance) else { return NSNull() }
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.5)
            guard let focused = copy(root, kAXFocusedUIElementAttribute) else { return NSNull() }
            let element = focused as! AXUIElement
            var json = describe(element)
            json["app"] = app.localizedName ?? ""
            json["value"] = copy(element, kAXValueAttribute) as? String ?? ""
            json["selectedText"] = copy(element, kAXSelectedTextAttribute) as? String ?? ""
            return json
        default:
            throw call.unknown()
        }
    }

    private static func target(_ call: WebGizmoCall) throws -> NSRunningApplication {
        // A named app that is not there is an error, never the app in front: acting on the wrong app is worse than not acting.
        if let pid = call.args["app"] as? Int {
            guard pid > 0, let app = NSRunningApplication(processIdentifier: pid_t(pid)) else { throw WebGizmo.Problem("ax.find: no app with pid \(pid)") }
            return app
        }
        if let id = call.args["app"] as? String {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else {
                throw WebGizmo.Problem("ax.find: \(id) is not running")
            }
            return app
        }
        guard let app = WebGizmoBridge.frontApp(call.instance) else { throw WebGizmo.Problem("ax.find: no app in front") }
        return app
    }

    private static func element(_ call: WebGizmoCall) throws -> AXUIElement {
        guard let element = elements[call.string("ref")] else {
            throw WebGizmo.Problem("ax: \(call.string("ref")) is gone; find the element again with ax.find or ax.focused")
        }
        return element
    }

    private static func copy(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        (copy(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    private static func describe(_ element: AXUIElement) -> [String: Any] {
        let ref = "ax\(UUID().uuidString.prefix(8))"
        elements[ref] = element
        order.append(ref)
        if order.count > 2000 { elements[order.removeFirst()] = nil }
        var point = CGPoint.zero, size = CGSize.zero
        if let value = copy(element, kAXPositionAttribute) { AXValueGetValue(value as! AXValue, .cgPoint, &point) }
        if let value = copy(element, kAXSizeAttribute) { AXValueGetValue(value as! AXValue, .cgSize, &size) }
        let value = copy(element, kAXValueAttribute)
        return ["ref": ref, "role": copy(element, kAXRoleAttribute) as? String ?? "", "title": copy(element, kAXTitleAttribute) as? String ?? "",
                "description": copy(element, kAXDescriptionAttribute) as? String ?? "",
                "placeholder": copy(element, kAXPlaceholderValueAttribute) as? String ?? "", "identifier": copy(element, kAXIdentifierAttribute) as? String ?? "",
                "value": (value as? String).map { String($0.prefix(200)) } ?? (value as? NSNumber)?.stringValue ?? "",
                "enabled": (copy(element, kAXEnabledAttribute) as? Bool) ?? true,
                "x": point.x, "y": point.y, "width": size.width, "height": size.height]
    }
}
