import AppKit

/// `gizmate.menubar`: one item of a gizmo's own in the menu bar, showing
/// text, a symbol or a picture, with a menu or a click.
enum MenubarComponent: WebGizmoComponent {
    static let namespace = "menubar"

    static let js = """
        menubar: {
          set: (item = {}) => post('menubar.set', item),
          remove: () => post('menubar.remove'),
          on: (fn) => sub('menubar', fn),
        },
    """

    static let docs = """
    // The menu bar (a resident's own item; it goes when the gizmo does)
    menubar.set({title?, symbol?, image?: path, tooltip?, menu?: [{label, id?, checked?, enabled?} | '-']})
        // call again to change it (a live reading: set it every few seconds)
    menubar.remove(); menubar.on((event) => void)  // {click: true} without a menu, {id} for a menu choice
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "set":
            guard call.acts("show a menu bar item") else { return true }
            let item = call.instance.statusItem ?? GizmoStatusItem(instance: call.instance)
            call.instance.statusItem = item
            item.update(call.args)
            return true
        case "remove":
            call.instance.statusItem?.remove()
            call.instance.statusItem = nil
            return true
        default:
            throw call.unknown()
        }
    }
}

@MainActor
final class GizmoStatusItem: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private weak var instance: WebGizmoInstance?
    private var ids: [Int: String] = [:]

    init(instance: WebGizmoInstance) {
        self.instance = instance
        super.init()
        item.button?.target = self
        item.button?.action = #selector(clicked)
    }

    func update(_ args: [String: Any]) {
        guard let button = item.button else { return }
        button.title = args["title"] as? String ?? ""
        if let symbol = args["symbol"] as? String, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            image.isTemplate = true
            button.image = image
        } else if let path = args["image"] as? String, let image = NSImage(contentsOfFile: (path as NSString).expandingTildeInPath) {
            image.size = NSSize(width: 18 * image.size.width / max(image.size.height, 1), height: 18)
            button.image = image
        } else {
            button.image = nil
        }
        button.imagePosition = button.title.isEmpty ? .imageOnly : .imageLeading
        button.toolTip = args["tooltip"] as? String
        guard let entries = args["menu"] as? [Any], !entries.isEmpty else { item.menu = nil; return }
        let menu = NSMenu()
        ids = [:]
        for (index, entry) in entries.enumerated() {
            guard let entry = entry as? [String: Any] else { menu.addItem(.separator()); continue }
            let choice = NSMenuItem(title: entry["label"] as? String ?? "", action: #selector(chose(_:)), keyEquivalent: "")
            choice.target = self
            choice.tag = index
            choice.state = entry["checked"] as? Bool == true ? .on : .off
            choice.isEnabled = entry["enabled"] as? Bool ?? true
            ids[index] = entry["id"] as? String ?? choice.title
            menu.addItem(choice)
        }
        item.menu = menu
    }

    @objc private func clicked() { instance?.emit("menubar", ["click": true]) }
    @objc private func chose(_ sender: NSMenuItem) { instance?.emit("menubar", ["id": ids[sender.tag] ?? sender.title]) }

    func remove() { NSStatusBar.system.removeStatusItem(item) }
}
