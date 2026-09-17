import AppKit
import GizmateToolAgentCore

/// The one place Gizmate sends an Apple event on a gizmo's behalf.
///
/// A script may not drive another application, and the reason is identity,
/// not danger: `osascript` from a gizmo's python raises macOS's Automation
/// prompt in the terminal's name, which no agent can answer, no headless
/// preview can pass, and which outlives the run. Sent from the app bundle the
/// person installed, the same event raises Gizmate's own prompt, once,
/// visibly, and the grant is Gizmate's afterwards. So "a script may not drive
/// another app" is not a capability Gizmate lacks; it is a capability that
/// belongs here, behind a closed catalog, rather than in arbitrary code.
///
/// What it deliberately does not do is UI scripting: clicking menu items by
/// title through System Events. Menu titles are localised, they move between
/// versions, and a wrong path does nothing at all rather than failing, which
/// is the confidently-broken half-gizmo the catalog exists to refuse. Every
/// capability built on this talks to an application's own scripting
/// dictionary, where the verbs are published and stable.
enum AppleEventBroker {
    /// Runs `source` on the main thread, where `NSAppleScript` lives.
    ///
    /// `subject` opens the failure sentence ("The appearance was not
    /// changed"), and `target` names the application whose Automation switch
    /// the person may have to flip, because the one thing a person needs from
    /// this error is which row of System Settings to look at.
    @MainActor
    static func run(_ source: String, subject: String, target: String) throws -> NSAppleEventDescriptor {
        guard let script = NSAppleScript(source: source) else {
            throw GizmoPlatformError.execution("\(subject): the script could not be compiled.")
        }
        var failure: NSDictionary?
        let result = script.executeAndReturnError(&failure)
        if let failure {
            let message = failure[NSAppleScript.errorMessage] as? String
                ?? "\(target) answered with error \(failure[NSAppleScript.errorNumber] ?? "?")"
            throw GizmoPlatformError.execution("\(subject): \(message). When macOS asks whether Gizmate may control \(target), allow it; the switch is in System Settings › Privacy & Security › Automation.")
        }
        return result
    }

    /// An application's scripting dictionary answers only while it is
    /// running, and `tell application "X"` launches it to ask. So a gizmo
    /// that controls something the person is listening to must know whether
    /// they are listening to it, without starting it to find out.
    @MainActor
    static func isRunning(bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    static func isInstalled(bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }
}
