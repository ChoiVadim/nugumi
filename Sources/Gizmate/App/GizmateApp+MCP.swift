import AppKit
import Foundation

/// Lifecycle of the MCP server (declared as `mcpServer` in GizmateApp.swift)
/// and the two facts the Coding agents page needs from the app.
extension GizmateApp {
    func startMCPServer() {
        mcpServer.start()
        if case .failed(let reason) = mcpServer.state {
            // Also a published state on Home; the log is for the case where
            // nobody opens it and a harness just cannot connect.
            NSLog("Gizmate MCP server did not start: %@", reason)
        }
        // Keep ~/.local/bin/gizmo pointing at this build's shim, so the line
        // Home shows is the same on every Mac. Failure only lengthens that
        // line to the absolute path; it is not worth an alert.
        if let shim = mcpShimURL {
            do { try MCPShimLink.install(shim: shim) }
            catch { NSLog("Gizmate could not link %@: %@", MCPShimLink.displayPath, error.localizedDescription) }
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

    var agentServer: MCPServer? { mcpServer }

    /// `Run ~/.local/bin/gizmo setup`, or the absolute shim path when the link
    /// could not be made. An isolated data root (environment or a development
    /// Info.plist key) is something a harness spawning the shim would not
    /// inherit, so it rides along as `--socket`.
    var agentConnectLine: String? {
        guard let shim = mcpShimURL else { return nil }
        let command = MCPShimLink.isInstalled(for: shim) ? MCPShimLink.displayPath : shim.path
        return AgentConnectCommand.line(command: command, socket: GizmatePaths.isIsolated ? GizmatePaths.mcpSocket : nil)
    }
}
