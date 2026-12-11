import AppKit
import ApplicationServices

/// `gizmate.apps`, `gizmate.menus`, `gizmate.spotlight`: what is installed
/// and running, the menu commands of the app in front, and Spotlight search.
enum AppsComponent: WebGizmoComponent {
    static let namespace = "apps"

    static let js = """
        apps: {
          running: () => post('apps.running'),
          installed: () => post('apps.installed'),
          info: (app) => post('apps.info', { app: String(app) }),
          launch: (app) => post('apps.launch', { app: String(app) }),
          activate: (app) => post('apps.activate', { app: String(app) }),
          hide: (app) => post('apps.hide', { app: String(app) }),
          unhide: (app) => post('apps.unhide', { app: String(app) }),
          quit: (app, options = {}) => post('apps.quit', { app: String(app), ...options }),
          script: (source, options = {}) => post('apps.script', { source: String(source), ...options }),
        },
        menus: {
          list: (options = {}) => post('menus.list', options),
          press: (path) => post('menus.press', { path }),
        },
        spotlight: {
          search: (query, options = {}) => post('spotlight.search', { query: String(query), ...options }),
          info: (path) => post('spotlight.info', { path: String(path) }),
        },
    """

    static let docs = """
    // Apps. app is a bundle ID, a pid or a path to an .app; an app's icon is gizmate.thumbnail(path)
    apps.running(): Promise<{name, bundleID, pid, path, active, hidden}[]>   // the person's apps, not background agents
    apps.installed(): Promise<{name, bundleID, path, version}[]>   // /Applications, ~/Applications, /System/Applications
    apps.info(app): Promise<{name, bundleID, path, version, build} | null>   // any app, also one not installed (on a disk image)
    apps.launch(app); apps.activate(app); apps.hide(app); apps.unhide(app); apps.quit(app, {force?})
    apps.script(source, {language?: 'javascript' | 'applescript', args?: string[], readOnly?, timeout?: 30}?): Promise<string>
        // a script for apps with a scripting dictionary (Things, OmniFocus, Mail, Music, Keynote, Finder): JXA by default, its
        // run(argv) gets args, and its result comes back as text (JSON.stringify an object). macOS asks the person once per app to
        // let Gizmate control it; the error says when that question is waiting. readOnly: true promises it only reads, and then it
        // runs in a ring preview too; anything else is not performed there
    // The menu bar of the app in front (Accessibility). List, then press a path the list returned:
    // titles are localised, so never write one into a gizmo
    menus.list({depth?}?): Promise<{path: [title], title, shortcut, enabled}[]>
    menus.press(path): Promise<true>
    // Spotlight
    spotlight.search(query, {limit?, onlyIn?: folder, kind?: 'app'|'folder'|'image'|'pdf'|'document'}?): Promise<{name, path, kind, modified}[]>
    spotlight.info(path): Promise<{[attribute]: value}>   // every Spotlight attribute of a file, as mdls shows them:
        // kMDItemDateAdded (when it came into its folder), kMDItemWhereFroms (the page it was downloaded from), kMDItemContentType...; dates in ms
        // names containing query, newest first; in the home folder unless onlyIn says otherwise (apps: everywhere)
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "script":
            let source = call.string("source")
            let javascript = call.string("language") != "applescript"
            guard call.bool("readOnly") == true || call.acts("run a script in another app") else { return "" }
            let arguments = (call.args["args"] as? [Any] ?? []).map { "\($0)" }
            let timeout = min(max(call.number("timeout") ?? 30, 1), 300)
            let result = await WebGizmoBridge.exec("osascript \(javascript ? "-l JavaScript " : "")-e \"$1\" \"${@:2}\"", args: [source] + arguments,
                                                   cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: timeout)
            let error = (result["stderr"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard result["code"] as? Int == 0 else {
                if error.contains("-1743") || error.contains("Not authorized") {
                    throw WebGizmo.Problem("apps.script: the person said no to Gizmate controlling that app; they can allow it in System Settings › Privacy & Security › Automation")
                }
                if error.contains("-1712") || error.isEmpty {
                    throw WebGizmo.Problem("apps.script: the app did not answer in time. macOS may be asking the person to let Gizmate control it, or the app is busy with a window of its own")
                }
                throw WebGizmo.Problem("apps.script: \(error)")
            }
            return (result["stdout"] as? String ?? "").trimmingCharacters(in: .newlines)
        case "running":
            let me = ProcessInfo.processInfo.processIdentifier
            return NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != me }.map {
                ["name": $0.localizedName ?? "", "bundleID": $0.bundleIdentifier ?? "", "pid": Int($0.processIdentifier),
                 "path": $0.bundleURL?.path ?? "", "active": $0.isActive, "hidden": $0.isHidden] as [String: Any]
            }
        case "installed":
            return await Task.detached { installed() }.value
        case "info":
            guard let url = appURL(call.string("app"), in: call), FileManager.default.fileExists(atPath: url.path) else { return NSNull() }
            return describe(url.path)
        case "launch":
            guard call.acts("open \(call.string("app"))") else { return true }
            guard let url = appURL(call.string("app"), in: call) else { throw WebGizmo.Problem("apps.launch: no app \(call.string("app"))") }
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return true
        case "activate", "hide", "unhide", "quit":
            guard let app = running(call.string("app")) else { throw WebGizmo.Problem("apps.\(call.name): \(call.string("app")) is not running") }
            guard call.acts("\(call.name) \(app.localizedName ?? "")") else { return true }
            switch call.name {
            case "activate": return app.activate()
            case "hide": return app.hide()
            case "unhide": return app.unhide()
            default: return call.bool("force") == true ? app.forceTerminate() : app.terminate()
            }
        default:
            throw call.unknown()
        }
    }

    private static func running(_ id: String) -> NSRunningApplication? {
        if let pid = Int32(id) { return NSRunningApplication(processIdentifier: pid) }
        return NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == id || $0.bundleURL?.path == id }
    }

    private static func appURL(_ id: String, in call: WebGizmoCall) -> URL? {
        if id.hasSuffix(".app") { return WebGizmoBridge.url(id, in: call.instance.gizmo) }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
    }

    nonisolated private static func installed() -> [[String: Any]] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let roots = ["/Applications", "/Applications/Utilities", "\(home)/Applications", "/System/Applications", "/System/Applications/Utilities"]
        var seen = Set<String>()
        return roots.flatMap { root -> [[String: Any]] in
            ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).filter { $0.hasSuffix(".app") }.compactMap { name in
                let path = "\(root)/\(name)"
                guard seen.insert(path).inserted else { return nil }
                return describe(path)
            }
        }.sorted { ($0["name"] as? String ?? "").localizedCaseInsensitiveCompare($1["name"] as? String ?? "") == .orderedAscending }
    }

    nonisolated private static func describe(_ path: String) -> [String: Any] {
        let bundle = Bundle(path: path), info = bundle?.infoDictionary ?? [:]
        let title = (bundle?.localizedInfoDictionary?["CFBundleDisplayName"] ?? info["CFBundleDisplayName"] ?? info["CFBundleName"]) as? String
        return ["name": title ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension, "bundleID": bundle?.bundleIdentifier ?? "",
                "path": path, "version": info["CFBundleShortVersionString"] as? String ?? "", "build": info["CFBundleVersion"] as? String ?? ""]
    }
}

// MARK: - Menus

enum MenusComponent: WebGizmoComponent {
    static let namespace = "menus"
    static let js = ""
    static let docs = ""

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        guard call.app.accessibilityIsTrusted() else { throw WebGizmo.Problem("menus: Gizmate needs Accessibility") }
        guard let app = WebGizmoBridge.frontApp(call.instance) else { throw WebGizmo.Problem("menus: no app in front") }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1)
        guard let bar = copy(root, kAXMenuBarAttribute) else { throw WebGizmo.Problem("menus: \(app.localizedName ?? "this app") has no menu bar") }
        switch call.name {
        case "list":
            var items: [[String: Any]] = []
            // The Apple menu is the system's, not the app's.
            for top in children(bar as! AXUIElement).dropFirst() {
                let title = copy(top, kAXTitleAttribute) as? String ?? ""
                for menu in children(top) { walk(menu, path: [title], depth: Int(call.number("depth") ?? 4), into: &items) }
            }
            return items
        case "press":
            let path = call.args["path"] as? [String] ?? []
            guard !path.isEmpty else { throw WebGizmo.Problem("menus.press: path is a list of titles from menus.list()") }
            var level: [AXUIElement] = children(bar as! AXUIElement)
            var found: AXUIElement?
            for (index, title) in path.enumerated() {
                guard let match = level.first(where: { copy($0, kAXTitleAttribute) as? String == title }) else {
                    throw WebGizmo.Problem("menus.press: no item \"\(title)\" at step \(index + 1); list the menus again")
                }
                found = match
                level = children(match).flatMap(children)
            }
            guard let item = found else { return false }
            guard copy(item, kAXEnabledAttribute) as? Bool != false else { throw WebGizmo.Problem("menus.press: \"\(path.last ?? "")\" is disabled right now") }
            guard call.acts("press \(path.joined(separator: " › "))") else { return true }
            return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
        default:
            throw call.unknown()
        }
    }

    private static func copy(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        copy(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func walk(_ menu: AXUIElement, path: [String], depth: Int, into items: inout [[String: Any]]) {
        guard depth > 0, items.count < 3000 else { return }
        for item in children(menu) {
            let title = copy(item, kAXTitleAttribute) as? String ?? ""
            guard !title.isEmpty else { continue }
            let submenus = children(item)
            if submenus.isEmpty {
                items.append(["path": path + [title], "title": title, "shortcut": shortcut(item), "enabled": copy(item, kAXEnabledAttribute) as? Bool ?? true])
            } else {
                for submenu in submenus { walk(submenu, path: path + [title], depth: depth - 1, into: &items) }
            }
        }
    }

    /// "⇧⌘S" from the item's command character and modifier mask.
    private static func shortcut(_ item: AXUIElement) -> String {
        guard let key = copy(item, kAXMenuItemCmdCharAttribute) as? String, !key.isEmpty else { return "" }
        let mask = copy(item, kAXMenuItemCmdModifiersAttribute) as? Int ?? 0
        var out = ""
        if mask & 4 != 0 { out += "⌃" }
        if mask & 2 != 0 { out += "⌥" }
        if mask & 1 != 0 { out += "⇧" }
        if mask & 8 == 0 { out += "⌘" }
        return out + key
    }
}

// MARK: - Spotlight

enum SpotlightComponent: WebGizmoComponent {
    static let namespace = "spotlight"
    static let js = ""
    static let docs = ""

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        if call.name == "info" {
            let url = WebGizmoBridge.url(call.string("path"), in: call.instance.gizmo)
            guard let item = MDItemCreateWithURL(nil, url as CFURL), let names = MDItemCopyAttributeNames(item),
                  let values = MDItemCopyAttributes(item, names) as? [String: Any] else {
                throw WebGizmo.Problem("spotlight.info: Spotlight has nothing on \(url.path)")
            }
            func plain(_ value: Any) -> Any {
                if let date = value as? Date { return date.timeIntervalSince1970 * 1000 }
                if let list = value as? [Any] { return list.map(plain) }
                if value is String || value is NSNumber { return value }
                return "\(value)"
            }
            return values.mapValues(plain)
        }
        guard call.name == "search" else { throw call.unknown() }
        let words = call.string("query").replacingOccurrences(of: "\"", with: "")
        guard !words.isEmpty else { return [] }
        let kinds: [String: String] = ["app": "com.apple.application-bundle", "folder": "public.folder", "image": "public.image",
                                       "pdf": "com.adobe.pdf", "document": "public.content"]
        var query = "kMDItemDisplayName == \"*\(words)*\"cd"
        if let kind = kinds[call.string("kind")] { query += " && kMDItemContentTypeTree == \"\(kind)\"" }
        // The person's files are in their home folder; apps are wherever apps are.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let folder = (call.args["onlyIn"] as? String).map { WebGizmoBridge.url($0, in: call.instance.gizmo).path }
            ?? (call.string("kind") == "app" ? nil : home)
        let arguments = folder.map { ["-onlyin", $0, query] } ?? [query]
        let limit = Int(call.number("limit") ?? 50)
        let result = await WebGizmoBridge.exec("mdfind \"$@\" | head -n \(limit * 10)", args: arguments,
                                               cwd: FileManager.default.homeDirectoryForCurrentUser, stdin: nil, timeout: 10)
        // What Spotlight's own window leaves out: hidden folders, insides of apps and packages, caches, dependencies.
        let noise = ["/.", ".app/", "/node_modules/", "/Library/Caches/", "/Library/Containers/", "/Library/Group Containers/", "/DerivedData/"]
        let paths = (result["stdout"] as? String ?? "").split(separator: "\n").map(String.init)
            .filter { path in !noise.contains { path.contains($0) } }
        let found = paths.map { path in
            let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.localizedTypeDescriptionKey, .contentModificationDateKey])
            return ["name": (path as NSString).lastPathComponent, "path": path, "kind": values?.localizedTypeDescription ?? "",
                    "modified": (values?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000] as [String: Any]
        }
        return Array(found.sorted { ($0["modified"] as? Double ?? 0) > ($1["modified"] as? Double ?? 0) }.prefix(limit))
    }
}
