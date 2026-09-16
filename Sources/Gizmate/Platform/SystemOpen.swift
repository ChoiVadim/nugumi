import AppKit
import GizmateToolAgentCore

/// `system.open`: a URL or a file, opened in its default application or in
/// the one `config.app` names, through NSWorkspace.
///
/// tester1 round 15, request 8: "open the URL in my clipboard in the
/// browser" had no native action, so a one-line job took the python
/// runtime and `subprocess.run(["open", url])`, which staging now refuses
/// by name (`GizmoScriptScan`).
enum SystemOpen {
    static let capability = "system.open"

    /// Where a named application is looked for, in order, after its name
    /// is tried as a bundle id.
    static let applicationFolders = [
        "/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
        NSHomeDirectory() + "/Applications",
    ]

    /// The text forms a target takes. A URL is the first `scheme://…` in the
    /// text, so a link among other words opens; a whole text of the shape
    /// `mailto:…`, `tel:…`, `sms:…`, `facetime:…` or `x-apple.…:…` is one
    /// too. A bare domain (example.com, localhost:8080) is given http(s).
    private static let embeddedURL = try! NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9+.\-]*://[^\s<>"]+"#)
    private static let schemeOnlyURL = try! NSRegularExpression(pattern: #"^(?:mailto|tel|sms|facetime|facetime-audio|x-apple\.[A-Za-z0-9.\-]+):\S+$"#)
    private static let bareHost = try! NSRegularExpression(pattern: #"^(?:localhost|[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,})(?::\d{1,5})?(?:/\S*)?$"#)

    /// What the target input names: a file value's originalPath (or path), a
    /// path, or a URL. Named refusals for the rest, so an agent reads which
    /// of the three shapes the value missed.
    static func target(_ value: GizmoValueV2?, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) throws -> URL {
        guard let value else { throw GizmoPlatformError.missingInput("target") }
        if let file = value.objectValue {
            guard let path = file["originalPath"]?.stringValue ?? file["path"]?.stringValue else {
                throw GizmoPlatformError.execution("target is a record without a path; a file value has path and, for the person's own file, originalPath.")
            }
            guard exists(path) else { throw GizmoPlatformError.execution("\(path) no longer exists, so there is nothing to open.") }
            return URL(fileURLWithPath: path)
        }
        guard let text = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw GizmoPlatformError.execution("target is empty: nothing to open. It takes a URL, a bare domain or the path of a file or folder on this Mac.")
        }
        let whole = NSRange(text.startIndex..., in: text)
        if let match = embeddedURL.firstMatch(in: text, range: whole), let range = Range(match.range, in: text),
           let url = URL(string: trimmedLink(String(text[range]))) {
            return url
        }
        if schemeOnlyURL.firstMatch(in: text, range: whole) != nil, let url = URL(string: text) { return url }
        if text.hasPrefix("/") || text.hasPrefix("~") || text.hasPrefix(".") {
            let path = (text as NSString).expandingTildeInPath
            guard exists(path) else { throw GizmoPlatformError.execution("\(text) is not a file or folder on this Mac, so there is nothing to open.") }
            return URL(fileURLWithPath: path)
        }
        if bareHost.firstMatch(in: text, range: whole) != nil,
           let url = URL(string: (text.hasPrefix("localhost") ? "http://" : "https://") + text) {
            return url
        }
        let preview = text.count > 80 ? String(text.prefix(79)) + "…" : text
        throw GizmoPlatformError.execution("\"\(preview)\" is not a URL, a bare domain or the path of a file or folder on this Mac, so there is nothing to open.")
    }

    /// A link taken out of prose loses the punctuation that closed the
    /// sentence around it, and a closing bracket only when nothing in the
    /// link opened one.
    static func trimmedLink(_ link: String) -> String {
        var link = Substring(link)
        while let last = link.last {
            if ".,;:!?'\"".contains(last) { link = link.dropLast(); continue }
            if let open = [")": "(", "]": "[", "}": "{", ">": "<"][String(last)],
               link.filter({ String($0) == open }).count < link.filter({ $0 == last }).count {
                link = link.dropLast(); continue
            }
            break
        }
        return String(link)
    }

    /// The application `config.app` names: a bundle id, a name looked for in
    /// the application folders (case-insensitively, with or without .app),
    /// or the path of a .app. Nil when none is found.
    static func applicationURL(named name: String, byBundleID: (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
                               folders: [String] = applicationFolders, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if name.hasPrefix("/") || name.hasPrefix("~") {
            let path = (name as NSString).expandingTildeInPath
            return exists(path) ? URL(fileURLWithPath: path) : nil
        }
        if let url = byBundleID(name) { return url }
        let file = name.lowercased().hasSuffix(".app") ? name : name + ".app"
        for folder in folders {
            // The listing first, for the name as Finder spells it; the
            // direct check covers a folder that cannot be listed.
            if let entries = try? FileManager.default.contentsOfDirectory(atPath: folder),
               let match = entries.first(where: { $0.caseInsensitiveCompare(file) == .orderedSame }) {
                return URL(fileURLWithPath: folder + "/" + match)
            }
            let direct = folder + "/" + file
            if exists(direct) { return URL(fileURLWithPath: direct) }
        }
        return nil
    }

    /// Opens through NSWorkspace, in the named application when there is
    /// one, and returns the name of the application that opened it. Its
    /// errors say what macOS said ("no application knows how to open" a
    /// scheme, an app that would not launch).
    @MainActor
    static func perform(_ target: URL, with application: URL?) async throws -> String? {
        let configuration = NSWorkspace.OpenConfiguration()
        let opened: NSRunningApplication
        do {
            if let application {
                opened = try await NSWorkspace.shared.open([target], withApplicationAt: application, configuration: configuration)
            } else {
                opened = try await NSWorkspace.shared.open(target, configuration: configuration)
            }
        } catch {
            throw GizmoPlatformError.execution("\(target.isFileURL ? target.path : target.absoluteString) was not opened: \(error.localizedDescription)")
        }
        return opened.localizedName ?? opened.bundleURL.map(appName)
    }

    static func appName(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }
}

extension GizmoNativeExecutors {
    /// `system.open`: the target input, a URL or a file, in its default
    /// application or in the one config.app names; `open` performs it and
    /// names the application that opened it. The line saying so is the text
    /// output and the run's log, which the Ring shows for a tool that
    /// declares no outputs (tester1 round 16 N9).
    static func open(_ context: GizmoExecutionContext, open: (URL, URL?) async throws -> String?) async throws -> GizmoExecutionResult {
        let target = try SystemOpen.target(context.inputs["target"])
        var application: URL?
        if let name = context.operation.execution.config["app"]?.stringValue {
            guard let url = SystemOpen.applicationURL(named: name) else {
                throw GizmoPlatformError.execution("No application called \"\(name)\" is on this Mac: it is not a bundle id and no \(name).app is in \(SystemOpen.applicationFolders.joined(separator: ", ")). Name the app as it appears in Finder, or its bundle id, or drop config.app for the default one.")
            }
            application = url
        }
        let opener = try await open(target, application) ?? application.map(SystemOpen.appName)
        let what = target.isFileURL ? target.path : target.absoluteString
        let text = "Opened \(what)\(opener.map { " in \($0)" } ?? "")."
        var outputs: [String: GizmoValueV2] = [:]
        if context.operation.output(named: "text") != nil { outputs["text"] = .string(text) }
        var receipt: [String: GizmoValueV2] = [target.isFileURL ? "path" : "url": .string(what)]
        if let opener { receipt["app"] = .string(opener) }
        return .init(outputs: outputs, logs: text, receipt: receipt)
    }
}
