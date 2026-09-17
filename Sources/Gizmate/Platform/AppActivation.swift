import AppKit
import GizmateToolAgentCore

/// `app.activate`: bring an application to the front, launching it if it is
/// not running.
///
/// No Apple event and so no Automation prompt: this is `NSWorkspace`, which
/// a script is refused only because a script that can raise a prompt in the
/// terminal's name is a script whose run nobody can finish.
enum AppActivation {
    static let capability = "app.activate"

    /// Where an application is looked for when it is neither running nor a
    /// bundle id. Not recursive: `/Applications/Utilities` is a folder, and
    /// walking the disk to guess at a name is how a gizmo opens the wrong
    /// thing. The refusal names what is running instead.
    static let searchDirectories = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]

    @MainActor
    static func resolve(_ wanted: String) -> Either {
        let needle = wanted.lowercased()
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        if let app = running.first(where: { $0.bundleIdentifier?.lowercased() == needle })
            ?? running.first(where: { $0.localizedName?.lowercased() == needle }) {
            return .running(app)
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: wanted) { return .installed(url) }
        for directory in searchDirectories {
            let candidate = URL(fileURLWithPath: directory).appendingPathComponent(wanted + ".app")
            if FileManager.default.fileExists(atPath: candidate.path) { return .installed(candidate) }
        }
        return .unknown(running.compactMap(\.localizedName).sorted())
    }

    enum Either {
        case running(NSRunningApplication)
        case installed(URL)
        case unknown([String])
    }

    @MainActor
    static func activate(_ wanted: String) throws -> String {
        switch resolve(wanted) {
        case .running(let app):
            app.activate()
            return app.localizedName ?? wanted
        case .installed(let url):
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return url.deletingPathExtension().lastPathComponent
        case .unknown(let running):
            let list = running.isEmpty ? "nothing with a window is running" : "running now: " + running.joined(separator: ", ")
            throw GizmoPlatformError.execution("No application on this Mac is called \"\(wanted)\", and it is no bundle id either (\(list)). Pass an application's name as the Mac shows it, or its bundle id (com.apple.Safari).")
        }
    }
}

extension GizmoNativeExecutors {
    /// `app.activate`: the app input names it, and the reply says what came
    /// to the front. Refused on a locked screen for the reason the appearance
    /// switch is: nothing the person cannot see is brought forward.
    static func activateApp(_ context: GizmoExecutionContext, screenLocked: Bool = false,
                            activate: (String) throws -> String) throws -> GizmoExecutionResult {
        guard let wanted = context.inputs["app"]?.stringValue, !wanted.isEmpty else {
            throw GizmoPlatformError.missingInput("app")
        }
        guard !screenLocked else { throw GizmoPlatformError.execution(ScreenLock.activateRefusal) }
        let name = try activate(wanted)
        let text = "\(name) is at the front."
        var outputs: [String: GizmoValueV2] = [:]
        if context.operation.output(named: "text") != nil { outputs["text"] = .string(text) }
        if context.operation.output(named: "app") != nil { outputs["app"] = .string(name) }
        return .init(outputs: outputs, logs: text, receipt: ["app": .string(name)])
    }
}
