import AppKit
import Foundation

/// Lifecycle of the MCP server (declared as `mcpServer` in GizmateApp.swift)
/// and the two facts the Coding agents page needs from the app.
extension GizmateApp {
    func startMCPServer() {
        mcpServer.start()
        if case .failed(let reason) = mcpServer.state {
            // Also a published state on the settings page; the log is for the
            // case where nobody opens it and a harness just cannot connect.
            NSLog("Gizmate MCP server did not start: %@", reason)
        }
    }

    func stopMCPServer() {
        mcpServer.stop()
    }

    /// The stdio shim a harness spawns. It sits beside the app executable in
    /// both modes — `Contents/MacOS/gizmo` in the bundle, `.build/debug/gizmo`
    /// under `swift run` — where it only exists after a `swift build`, since
    /// `swift run Gizmate` builds that one product.
    var mcpShimURL: URL? {
        guard let executable = Bundle.main.executableURL else { return nil }
        let shim = executable.deletingLastPathComponent().appendingPathComponent("gizmo")
        return FileManager.default.isExecutableFile(atPath: shim.path) ? shim : nil
    }
}
