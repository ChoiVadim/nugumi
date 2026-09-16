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

    var agentServer: MCPServer? { mcpServer }

    /// An isolated root comes from the environment or a development Info.plist
    /// key; a harness spawning the shim inherits neither.
    var mcpSocketOverride: URL? { GizmatePaths.isIsolated ? GizmatePaths.mcpSocket : nil }

    func agentHarnessExecutable(_ harness: AgentHarness) -> URL? { harness.executable() }

    func connectAgentHarness(_ harness: AgentHarness) async -> AgentHarnessConnectResult {
        guard let shim = mcpShimURL else {
            return .failure("The gizmo shim is not built beside the app. Run swift build first.")
        }
        guard let executable = agentHarnessExecutable(harness) else {
            return .failure("\(harness.displayName) was not found in \(AgentHarness.searchDirectories(home: NSHomeDirectory()).joined(separator: ", ")).")
        }
        return await AgentHarnessRegistrar.run(
            executable: executable,
            arguments: harness.registrationArguments(shim: shim, socket: mcpSocketOverride),
            home: NSHomeDirectory()
        )
    }
}
