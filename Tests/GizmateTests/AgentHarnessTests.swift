import XCTest
@testable import Gizmate

/// The registration commands are the documented ones, word for word; a
/// harness parses everything after `--` as the server command.
final class AgentHarnessTests: XCTestCase {
    private let shim = URL(fileURLWithPath: "/Applications/Gizmate.app/Contents/MacOS/gizmo")

    func testClaudeCodeRegistersAUserScopedStdioServer() {
        XCTAssertEqual(
            AgentHarness.claudeCode.registrationArguments(shim: shim, socket: nil),
            ["mcp", "add", "--scope", "user", "gizmate", "--", shim.path, "mcp"]
        )
        XCTAssertEqual(
            AgentHarness.claudeCode.registrationCommand(shim: shim, socket: nil),
            "claude mcp add --scope user gizmate -- \(shim.path) mcp"
        )
    }

    func testCodexRegistersAStdioServer() {
        XCTAssertEqual(
            AgentHarness.codex.registrationArguments(shim: shim, socket: nil),
            ["mcp", "add", "gizmate", "--", shim.path, "mcp"]
        )
    }

    func testAnIsolatedDataRootPassesTheSocketExplicitly() {
        let socket = URL(fileURLWithPath: "/tmp/g/mcp.sock")
        XCTAssertEqual(
            AgentHarness.codex.registrationArguments(shim: shim, socket: socket).suffix(4),
            [shim.path, "mcp", "--socket", "/tmp/g/mcp.sock"]
        )
        XCTAssertTrue(MCPClientConfig.json(shim: shim, socket: socket).contains(#""--socket""#))
    }

    func testClientConfigIsTheMCPServersShape() throws {
        let json = MCPClientConfig.json(shim: shim, socket: nil)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let servers = try XCTUnwrap(object["mcpServers"] as? [String: Any])
        let gizmate = try XCTUnwrap(servers["gizmate"] as? [String: Any])
        XCTAssertEqual(gizmate["command"] as? String, shim.path)
        XCTAssertEqual(gizmate["args"] as? [String], ["mcp"])
    }

    func testDetectionTakesTheFirstExecutableCandidate() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("harness-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: home) }
        let local = home.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        let codex = local.appendingPathComponent("codex")
        try Data("#!/bin/sh\n".utf8).write(to: codex)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: codex.path)

        let directories = [home.appendingPathComponent("missing").path, local.path]
        XCTAssertEqual(AgentHarness.codex.executable(in: directories)?.path, codex.path)
        XCTAssertNil(AgentHarness.claudeCode.executable(in: directories), "only what is really there")
        XCTAssertTrue(AgentHarness.searchDirectories(home: home.path).contains(local.path))
        XCTAssertEqual(AgentHarness.searchDirectories(home: home.path).first, "/opt/homebrew/bin")
    }

    func testRegistrarReportsExitStatusAndOutput() async {
        let sh = URL(fileURLWithPath: "/bin/sh")
        let ok = await AgentHarnessRegistrar.run(executable: sh, arguments: ["-c", "echo added; echo $PATH | tr ':' '\\n' | head -1"], home: "/tmp/h")
        XCTAssertEqual(ok, .success("added\n/bin"), "stdout is captured, the executable's own directory leads PATH")
        let failed = await AgentHarnessRegistrar.run(executable: sh, arguments: ["-c", "echo nope >&2; exit 3"], home: "/tmp/h")
        XCTAssertEqual(failed, .failure("nope"), "stderr is the message on failure")
        let silent = await AgentHarnessRegistrar.run(executable: sh, arguments: ["-c", "exit 2"], home: "/tmp/h")
        XCTAssertEqual(silent, .failure("sh exited with status 2."))
    }

    /// The one line Home shows. Short enough to paste into any agent's chat,
    /// self-contained enough that the agent needs nothing else from us.
    func testTheHomeLineTellsTheAgentToRunSetup() {
        XCTAssertEqual(
            AgentConnectCommand.line(shim: shim, socket: nil),
            "Set up Gizmate: run \"\(shim.path) setup\" and follow what it prints."
        )
        XCTAssertEqual(
            AgentConnectCommand.line(shim: shim, socket: URL(fileURLWithPath: "/tmp/g/mcp.sock")),
            "Set up Gizmate: run \"\(shim.path) setup --socket /tmp/g/mcp.sock\" and follow what it prints."
        )
    }
}
