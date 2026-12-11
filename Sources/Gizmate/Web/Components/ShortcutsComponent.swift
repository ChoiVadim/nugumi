import AppKit

/// `gizmate.shortcuts` and `gizmate.focus`: the person's own Shortcuts, and which
/// Focus is on. Apple gives apps no way to turn a Focus on or off; a Shortcut
/// with Set Focus does it, so a tool that needs that runs the person's Shortcut.
enum ShortcutsComponent: WebGizmoComponent {
    static let namespace = "shortcuts"

    static let js = """
        shortcuts: {
          list: () => post('shortcuts.list'),
          run: (name, input) => post('shortcuts.run', { name: String(name), ...(input == null ? {} : { input: String(input) }) }),
        },
        focus: {
          status: () => post('shortcuts.focus'),
          modes: () => post('shortcuts.focusModes'),
          set: (on = true, options = {}) => post('shortcuts.focusSet', { on: !!on, ...options }),
        },
    """

    static let docs = """
    // The person's Shortcuts, and Focus
    shortcuts.list(): Promise<string[]>           // the names of their shortcuts
    shortcuts.run(name, input?): Promise<string>  // runs one with text input; resolves with its output as text. Not run in a preview
    focus.status(): Promise<{on, id?, name?}>     // the Focus on now (Do Not Disturb, Work...), read from macOS's own record
    focus.modes(): Promise<{id, name}[]>          // the Focuses they have
    focus.set(on?, {focus?: name | id}?): Promise<{on, id?, name?}>   // a Focus on (until turned off) or off: Do Not Disturb, or the one
        // named ('Work', as focus.modes() lists them). A Focus the person has not made yet is not a reason to stop: build the
        // tool, and when focus.modes() lacks it, show a step that opens System Settings › Focus
        // (open('x-apple.systempreferences:com.apple.Focus-Settings.extension')) and asks them to add it, as a Connect… button does.
        // Apple lets no app do this itself, so the first time for each Focus Gizmate hands Shortcuts two small shortcuts of its own
        // (Gizmate Focus On / Off) and the person presses Add Shortcut on each; it waits for that (3 minutes), then runs them.
        // Resolves with focus.status() after. Not in a preview
    """

    private static var focusFolder: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/DoNotDisturb/DB") }

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        let temp = FileManager.default.temporaryDirectory
        switch call.name {
        case "list":
            let result = await WebGizmoBridge.exec("/usr/bin/shortcuts list", args: [], cwd: temp, stdin: nil, timeout: 20)
            return (result["stdout"] as? String ?? "").split(separator: "\n").map(String.init)
        case "run":
            let name = call.string("name")
            guard call.acts("run the shortcut \(name)") else { return "" }
            let input = temp.appending(path: "gizmate-shortcut-in-\(UUID().uuidString).txt")
            let output = temp.appending(path: "gizmate-shortcut-out-\(UUID().uuidString).txt")
            defer { try? FileManager.default.removeItem(at: input); try? FileManager.default.removeItem(at: output) }
            var arguments = [name, "--output-path", output.path]
            if let text = call.args["input"] as? String {
                try text.write(to: input, atomically: true, encoding: .utf8)
                arguments += ["--input-path", input.path]
            }
            let result = await WebGizmoBridge.exec("/usr/bin/shortcuts run \"$@\"", args: arguments, cwd: temp, stdin: nil, timeout: 120)
            guard result["code"] as? Int == 0 else {
                let error = (result["stderr"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                throw WebGizmo.Problem("shortcuts.run: \(name): \(error.isEmpty ? "it failed or does not exist; shortcuts.list() names theirs" : error)")
            }
            return (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        case "focus":
            let modes = focusModes()
            let records = (((json("Assertions.json")?["data"] as? [[String: Any]])?.first)?["storeAssertionRecords"] as? [[String: Any]]) ?? []
            guard let mode = records.compactMap({ ($0["assertionDetails"] as? [String: Any])?["assertionDetailsModeIdentifier"] as? String }).last else {
                return ["on": false]
            }
            return ["on": true, "id": mode, "name": modes.first { $0["id"] == mode }?["name"] ?? mode]
        case "focusModes":
            return focusModes()
        case "focusSet":
            let on = call.bool("on") != false
            guard call.acts("turn Do Not Disturb \(on ? "on" : "off")") else { return ["on": on] }
            let wanted = call.args["focus"] as? String
            let mode = wanted.flatMap { wanted in focusModes().first { $0["id"] == wanted || $0["name"]?.caseInsensitiveCompare(wanted) == .orderedSame } }
            if let wanted, mode == nil {
                throw WebGizmo.Problem("focus.set: there is no Focus \(wanted) on this Mac; the person makes it in System Settings › Focus (focus.modes() lists theirs)")
            }
            let suffix = mode.map { $0["id"] == "com.apple.donotdisturb.mode.default" ? "" : " (\($0["name"]!))" } ?? ""
            let name = (on ? "Gizmate Focus On" : "Gizmate Focus Off") + suffix
            try await FocusShortcuts.ensure(name, mode: suffix.isEmpty ? nil : mode)
            let result = await WebGizmoBridge.exec("/usr/bin/shortcuts run \"$1\"", args: [name], cwd: temp, stdin: nil, timeout: 60)
            guard result["code"] as? Int == 0 else {
                throw WebGizmo.Problem("focus.set: \((result["stderr"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))")
            }
            try? await Task.sleep(for: .seconds(1))
            return try await self.call(WebGizmoCall(name: "focus", args: [:], instance: call.instance, app: call.app))
        default:
            throw call.unknown()
        }
    }

    private static func json(_ file: String) -> [String: Any]? {
        guard let data = try? Data(contentsOf: focusFolder.appending(path: file)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func focusModes() -> [[String: String]] {
        let all = ((json("ModeConfigurations.json")?["data"] as? [[String: Any]])?.first)?["modeConfigurations"] as? [String: Any] ?? [:]
        return all.compactMap { id, value in
            ((value as? [String: Any])?["mode"] as? [String: Any])?["name"] as? String
        }.isEmpty ? [] : all.compactMap { id, value in
            guard let name = ((value as? [String: Any])?["mode"] as? [String: Any])?["name"] as? String else { return nil }
            return ["id": id, "name": name]
        }.sorted { $0["name"]! < $1["name"]! }
    }
}

/// Gizmate's two Do Not Disturb shortcuts, made here and signed on this Mac,
/// then handed to Shortcuts, which asks the person to add each (no app may
/// add one silently). The action is Shortcuts' own Set Focus.
enum FocusShortcuts {
    static func ensure(_ name: String, mode: [String: String]? = nil) async throws {
        let temp = FileManager.default.temporaryDirectory
        func installed() async -> Bool {
            let list = await WebGizmoBridge.exec("/usr/bin/shortcuts list", args: [], cwd: temp, stdin: nil, timeout: 20)
            return (list["stdout"] as? String ?? "").split(separator: "\n").contains { $0 == name }
        }
        if await installed() { return }
        let on = name.hasPrefix("Gizmate Focus On")
        var parameters: [String: Any] = ["Enabled": on]
        if on { parameters["AssertionType"] = "Turned Off" }
        if let mode, let id = mode["id"], let display = mode["name"] { parameters["FocusModes"] = ["Identifier": id, "DisplayString": display] }
        let workflow: [String: Any] = [
            "WFWorkflowActions": [["WFWorkflowActionIdentifier": "is.workflow.actions.dnd.set", "WFWorkflowActionParameters": parameters]],
            "WFWorkflowClientVersion": "2607.0.2", "WFWorkflowMinimumClientVersion": 900, "WFWorkflowMinimumClientVersionString": "900",
            "WFWorkflowIcon": ["WFWorkflowIconStartColor": 4282601983, "WFWorkflowIconGlyphNumber": 59511],
            "WFWorkflowImportQuestions": [], "WFWorkflowInputContentItemClasses": [], "WFWorkflowOutputContentItemClasses": [],
            "WFWorkflowTypes": [], "WFWorkflowHasShortcutInputVariables": false, "WFQuickActionSurfaces": [],
        ]
        let folder = temp.appending(path: "gizmate-focus-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let unsigned = folder.appending(path: "unsigned.shortcut"), signed = folder.appending(path: "\(name).shortcut")
        try PropertyListSerialization.data(fromPropertyList: workflow, format: .binary, options: 0).write(to: unsigned)
        let signing = await WebGizmoBridge.exec("/usr/bin/shortcuts sign --mode anyone --input \"$1\" --output \"$2\"", args: [unsigned.path, signed.path],
                                                cwd: temp, stdin: nil, timeout: 60)
        guard signing["code"] as? Int == 0, FileManager.default.fileExists(atPath: signed.path) else {
            throw WebGizmo.Problem("focus.set: Shortcuts would not sign Gizmate's shortcut: \(signing["stderr"] as? String ?? "")")
        }
        _ = await MainActor.run { NSWorkspace.shared.open(signed) }
        for _ in 0..<60 {
            try await Task.sleep(for: .seconds(3))
            if await installed() { return }
        }
        throw WebGizmo.Problem("focus.set: \(name) was not added in Shortcuts; press Add Shortcut there, then try again")
    }
}
