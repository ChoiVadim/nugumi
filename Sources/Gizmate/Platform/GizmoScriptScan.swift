import Foundation
import GizmateToolAgentCore

/// A python gizmo's script may not work the Mac around the closed catalog:
/// AppleScript, Scripting Bridge, a private framework, Accessibility calls
/// or posted key and mouse events.
/// The guide said never to each, and staging took all four of tester1's
/// packages that did anyway (round 13 N3). An agent that already knows the
/// old trick has no reason to read a rule against it, and the trick passes
/// previews, then raises a permission prompt that no agent can answer, or
/// breaks with the next macOS. Breadth that produces a broken
/// thing is worse than a refusal: staging refuses the script, names the
/// line, and names the catalog entry that does the job, or says none does.
///
/// A text scan, so a script written to fool it can. It catches the agent
/// that reached for the answer it already knew, which is the case that
/// happens.
enum GizmoScriptScan {
    /// A way around the catalog, known by a name on a line of code.
    struct Route {
        let does: String
        let markers: [String]
    }

    static let routes: [Route] = [
        .init(does: "runs AppleScript", markers: ["osascript", "NSAppleScript", "import applescript", "from applescript", "import appscript", "from appscript"]),
        .init(does: "drives an application through Scripting Bridge", markers: ["SBApplication", "ScriptingBridge"]),
        .init(does: "loads a private framework", markers: ["PrivateFrameworks"]),
        .init(does: "calls Accessibility", markers: ["AXUIElement"]),
        // tester1 round 14 R2: CGEventPost typed into the front app, which on
        // a locked screen is loginwindow; pyautogui and pynput wrap it.
        .init(does: "posts keyboard or mouse events", markers: ["CGEventPost", "CGEventCreateKeyboardEvent", "CGEventCreateMouseEvent", "pyautogui", "pynput"]),
        // tester1 round 15, request 8: a one-line open took the python
        // runtime, while system.open takes no runtime and no consent.
        .init(does: "opens a URL or file through the open command", markers: openMarkers),
        // tester1 round 16 N6: pyobjc's NSWorkspace is the same open.
        .init(does: "opens a URL or file through NSWorkspace", markers: workspaceOpenMarkers),
    ]

    /// `subprocess.run(["open", url])` or `(("open", url))`, a command held
    /// first (`cmd = ("open", url)`), `os.system("open …")` and
    /// `os.system(f"open {url}")`, open at its full path, and python's
    /// webbrowser module, which runs open itself. Not python's own `open(`,
    /// which reads a file, and not a key: `quote["open"]` and
    /// `quote.get("open", 0)` read a price.
    static let openMarkers = ["[\"open\",", "['open',", "((\"open\",", "(('open',", "= (\"open\",", "= ('open',",
                              "(\"open ", "('open ", "(f\"open ", "(f'open ", "/usr/bin/open", "webbrowser"]

    /// NSWorkspace's open calls as pyobjc spells them. Not NSWorkspace
    /// itself, which also names the front application.
    static let workspaceOpenMarkers = ["openURL_", "openURLs_", "openFile_", "openApplicationAtURL_", "launchApplication_"]

    /// What such a script is for, read from its code, and what does that in
    /// the catalog. `entries` are the capabilities_list names the sentence
    /// relies on; none means no entry does it, and the request is a gap.
    struct Need {
        let markers: [String]
        let says: String
        let entries: [String]
    }

    static let needs: [Need] = [
        .init(markers: ["dark mode", "appearance preferences", "AppleInterfaceStyle", "AppearanceTheme", "SkyLight"],
              says: "switching light and dark is the native capability system.appearance", entries: ["system.appearance"]),
        // The broker exists so these have an answer: an Apple event sent from
        // Gizmate's own bundle raises Gizmate's prompt, once, while the same
        // event from a script raises the terminal's, which nobody can answer.
        .init(markers: ["CNContactStore", "AddressBook", "tell application \"Contacts\""],
              says: "looking somebody up in Contacts is the native capability contacts.search", entries: ["contacts.search"]),
        .init(markers: ["EKReminder", "Reminders.app", "tell application \"Reminders\"", "requestFullAccessToReminders"],
              says: "reading and adding reminders is the pair reminders.list and reminders.create", entries: ["reminders.list", "reminders.create"]),
        .init(markers: ["to activate", "activateWithOptions", "activateIgnoringOtherApps", "NSRunningApplication"],
              says: "bringing an application to the front is the native capability app.activate", entries: ["app.activate"]),
        .init(markers: ["player state", "current track", "playpause", "next track", "previous track", "com.spotify.client"],
              says: "playing, pausing and skipping in Music or Spotify is the native capability music.control", entries: ["music.control"]),
        .init(markers: ["AXPosition", "AXSize", "AXFrame", "set position", "set size", "set bounds"],
              says: "moving or sizing the front window is the native capability window.place", entries: ["window.place"]),
        .init(markers: openMarkers + workspaceOpenMarkers,
              says: "opening a URL or a file in its application, or in a named one, is the native capability system.open", entries: ["system.open"]),
        .init(markers: ["display notification"],
              says: "a notification is delivery notification on a text output", entries: ["delivery.notification"]),
        .init(markers: ["application \"Calendar\"", "application \\\"Calendar\\\"", "application \"iCal\""],
              says: "reading the calendar is the native capability calendar.events, and adding an event is calendar.createEvent", entries: ["calendar.events", "calendar.createEvent"]),
        .init(markers: ["application \"Notes\"", "application \\\"Notes\\\""],
              says: "writing a note is delivery notes on a text output", entries: ["delivery.notes"]),
        .init(markers: ["say \"", "say \\\""],
              says: "speaking text is delivery speak on a text output", entries: ["delivery.speak"]),
        .init(markers: ["the clipboard"],
              says: "the clipboard is the acquisition clipboard on an input and delivery clipboard on an output", entries: ["clipboard", "delivery.clipboard"]),
        .init(markers: ["reveal"],
              says: "showing a file or folder in Finder is delivery reveal on a file output, or on a text output holding its path", entries: ["delivery.reveal"]),
        .init(markers: ["get selection", "selection as alias"],
              says: "the files selected in Finder are the acquisition finderSelection on a file input", entries: ["finderSelection"]),
        .init(markers: ["display dialog", "display alert", "choose from list"],
              says: "asking the person for text is the acquisition ask on a text input; a run never waits on a dialog", entries: ["ask"]),
        .init(markers: ["front window", "frontmost", "AXFocusedWindow", "AXFocusedApplication", "AXTitle", "active tab", "current tab", "front document"],
              says: "what the front application shows (its name, window title, a browser's page address and text, Finder's folder and selection) is the acquisition frontWindow on a record input", entries: ["frontWindow"]),
        .init(markers: ["keystroke", "key code", "click menu item", "click button",
                        "CGEventPost", "CGEventCreateKeyboardEvent", "CGEventCreateMouseEvent", "pyautogui", "pynput"],
              says: "typing keys or clicking in another application (delivery replace only puts a text output in place of the selected text)", entries: []),
    ]

    /// Refuses the first script, by path, that takes a route around the
    /// catalog. Scripts are the python operations' entries and any other
    /// .py file beside them.
    static func validate(_ manifest: GizmoManifestV2, files: [String: Data]) throws {
        let entries = Set(manifest.operations.filter { $0.execution.runtime == .python }.compactMap(\.execution.entry))
        guard !entries.isEmpty else { return }
        for path in files.keys.sorted() where entries.contains(path) || path.hasSuffix(".py") {
            guard let data = files[path], let refusal = refusal(file: path, source: String(decoding: data, as: UTF8.self)) else { continue }
            throw GizmoPlatformError.execution(refusal)
        }
    }

    static func refusal(file: String, source: String) -> String? {
        let code = source.components(separatedBy: .newlines).map(withoutComment)
        var found: [String] = []
        for route in routes {
            let lines = code.indices.filter { index in route.markers.contains { code[index].localizedCaseInsensitiveContains($0) } }
            guard let first = lines.first else { continue }
            let more = lines.count > 1 ? " (and \(lines.count - 1) more \(lines.count == 2 ? "line" : "lines"))" : ""
            found.append("line \(first + 1) \(route.does)\(more): \(excerpt(code[first]))")
        }
        guard !found.isEmpty else { return nil }

        let text = code.joined(separator: "\n")
        var matched = needs.filter { need in need.markers.contains { text.localizedCaseInsensitiveContains($0) } }
        // Placing a window finds the front one first; the need is the placing.
        if matched.contains(where: { $0.entries.contains("window.place") }) {
            matched.removeAll { $0.entries.contains("frontWindow") }
        }
        let covered = matched.filter { !$0.entries.isEmpty }.map(\.says)
        let gaps = matched.filter(\.entries.isEmpty).map(\.says)

        var message = "\(file) \(found.joined(separator: "; ")). A gizmo's script never works the Mac around the catalog, with AppleScript, Scripting Bridge, a private framework, Accessibility calls, posted key and mouse events, or the open command and NSWorkspace's open calls: macOS answers AppleScript and Accessibility with a permission prompt no agent can answer and that outlives the run, a posted event lands in whatever is in front, a private framework changes with any macOS update, and what open does is a native action that needs no python runtime and no consent for local code, so staging refuses it."
        if !covered.isEmpty {
            message += " What it does here is in capabilities_list: \(covered.joined(separator: "; ")). Build it with \(covered.count == 1 ? "that" : "those") instead and call gizmos_stage again."
        }
        if !gaps.isEmpty {
            message += " \(covered.isEmpty ? "What it does here" : "The rest") is not in the catalog: \(gaps.joined(separator: "; ")). That cannot be built yet; tell the person so rather than building around it."
        }
        if matched.isEmpty {
            message += " Build what it does with the capabilities_list entry that does it and call gizmos_stage again; if no entry does, that cannot be built yet, so tell the person so rather than building around it."
        }
        return message
    }

    /// The line without a trailing # comment; a # inside a string stays.
    private static func withoutComment(_ line: String) -> String {
        var quote: Character?
        var escaped = false
        for index in line.indices {
            let character = line[index]
            if escaped { escaped = false; continue }
            if character == "\\" { escaped = true; continue }
            if let open = quote {
                if character == open { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == "#" {
                return String(line[..<index])
            }
        }
        return line
    }

    private static func excerpt(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 120 ? String(trimmed.prefix(119)) + "…" : trimmed
    }
}
