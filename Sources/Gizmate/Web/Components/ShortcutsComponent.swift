import Foundation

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
        },
    """

    static let docs = """
    // The person's Shortcuts, and Focus
    shortcuts.list(): Promise<string[]>           // the names of their shortcuts
    shortcuts.run(name, input?): Promise<string>  // runs one with text input; resolves with its output as text. Not run in a preview
    focus.status(): Promise<{on, id?, name?}>     // the Focus on now (Do Not Disturb, Work...), read from macOS's own record
    focus.modes(): Promise<{id, name}[]>          // the Focuses they have
        // Turning a Focus on or off: Apple lets no app do it. A Shortcut with Set Focus does, so a tool that needs it asks the
        // person once to make one (say "Focus On" and "Focus Off") and runs it with shortcuts.run; check with focus.status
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
