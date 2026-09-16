import AppKit
import GizmateToolAgentCore

/// `system.appearance`: light, dark, or the other one, through the route
/// Apple supports for another process, System Events' appearance
/// preferences. The Automation prompt that raises is Gizmate's, shown once,
/// visibly, which the rule against driving other apps from a script allows:
/// it is the app asking.
///
/// tester1 round 12, request 1: "toggle dark mode from the ring" had no
/// native action and the guide bans osascript from a script, so the agent
/// loaded SkyLight's private theme call through ctypes, which any macOS
/// update may remove.
enum AppearanceMode: String, CaseIterable, Sendable {
    case dark, light, toggle

    static let names = allCases.map(\.rawValue).joined(separator: ", ")

    /// What `dark mode` is set to, in AppleScript.
    var expression: String {
        switch self {
        case .dark: "true"
        case .light: "false"
        case .toggle: "not dark mode"
        }
    }
}

enum SystemAppearance {
    static let capability = "system.appearance"

    /// Sets and reads back in one script, so the result is what the Mac
    /// shows, not what was asked.
    static func script(for mode: AppearanceMode) -> String {
        """
        tell application "System Events"
            tell appearance preferences
                set dark mode to \(mode.expression)
                return dark mode
            end tell
        end tell
        """
    }

    /// Runs the script on the main thread, where NSAppleScript lives, and
    /// answers whether dark mode is on afterwards.
    @MainActor
    static func run(_ source: String) throws -> Bool {
        guard let script = NSAppleScript(source: source) else { throw GizmoPlatformError.execution("The appearance script could not be compiled.") }
        var failure: NSDictionary?
        let result = script.executeAndReturnError(&failure)
        if let failure {
            let message = failure[NSAppleScript.errorMessage] as? String ?? "System Events answered with error \(failure[NSAppleScript.errorNumber] ?? "?")"
            throw GizmoPlatformError.execution("The appearance was not changed: \(message). When macOS asks whether Gizmate may control System Events, allow it; the switch is in System Settings › Privacy & Security › Automation.")
        }
        return result.booleanValue
    }
}

extension GizmoNativeExecutors {
    /// `system.appearance`: the mode input says dark, light or toggle; `run`
    /// performs the script and says whether dark mode is on afterwards.
    /// `screenLocked` is the same guard window.place has: nothing the
    /// person cannot see is switched.
    static func setAppearance(_ context: GizmoExecutionContext, screenLocked: Bool = false, run: (String) throws -> Bool) throws -> GizmoExecutionResult {
        guard let name = context.inputs["mode"]?.stringValue else { throw GizmoPlatformError.missingInput("mode") }
        guard let mode = AppearanceMode(rawValue: name) else {
            throw GizmoPlatformError.execution("mode \"\(name)\" is not an appearance: the modes are \(AppearanceMode.names).")
        }
        guard !screenLocked else { throw GizmoPlatformError.execution(ScreenLock.appearanceRefusal) }
        let dark = try run(SystemAppearance.script(for: mode))
        let text = dark ? "Dark mode is on." : "Light mode is on."
        var outputs: [String: GizmoValueV2] = [:]
        if context.operation.output(named: "text") != nil { outputs["text"] = .string(text) }
        if context.operation.output(named: "dark") != nil { outputs["dark"] = .bool(dark) }
        return .init(outputs: outputs, logs: text, receipt: ["mode": .string(mode.rawValue), "dark": .bool(dark)])
    }
}
