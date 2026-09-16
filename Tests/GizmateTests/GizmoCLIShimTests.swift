import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// The `gizmo` shim end to end: a real child process against a real socket.
/// The binary is a sibling of the test bundle in `.build/<config>/`, which
/// `swift test` always builds; under a runner that did not, the test skips
/// rather than fails.
@MainActor
final class GizmoCLIShimTests: XCTestCase {
    private var shim: URL {
        get throws {
            let url = Bundle(for: GizmoCLIShimTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("gizmo")
            guard FileManager.default.isExecutableFile(atPath: url.path) else {
                throw XCTSkip("gizmo is not built beside the test bundle")
            }
            return url
        }
    }

    private var server: MCPServer?
    private var socketPath: String?

    override func tearDown() async throws {
        server?.stop()
        if let socketPath { unlink(socketPath) }
    }

    private func startServer() -> String {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("shim-\(UUID().uuidString.prefix(8)).sock").path
        socketPath = path
        let server = MCPServer(socketURL: URL(fileURLWithPath: path)) {
            MCPSession(serverInfo: .init(name: "gizmate", version: "t")) { _, _ in .array([]) }
        }
        server.start()
        self.server = server
        return path
    }

    private struct Run {
        let process: Process
        let stdin: Pipe
        let stdout: Pipe
        let stderr: Pipe
    }

    private func launch(_ arguments: [String], environment: [String: String]? = nil) throws -> Run {
        let process = Process()
        process.executableURL = try shim
        process.arguments = arguments
        if let environment { process.environment = environment }
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        return Run(process: process, stdin: stdin, stdout: stdout, stderr: stderr)
    }

    private func waitForExit(_ process: Process, timeout: Duration = .seconds(10)) async throws -> Int32 {
        let deadline = ContinuousClock.now + timeout
        while process.isRunning {
            guard ContinuousClock.now < deadline else {
                process.terminate()
                throw NSError(domain: "GizmoCLIShimTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "shim did not exit"])
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        return process.terminationStatus
    }

    func testPumpsARequestToTheServerAndTheReplyBack() async throws {
        let path = startServer()
        let run = try launch(["mcp", "--socket", path])
        run.stdin.fileHandleForWriting.write(Data(#"{"jsonrpc":"2.0","id":9,"method":"ping"}"# .utf8 + [10]))

        var reply: String?
        for try await line in run.stdout.fileHandleForReading.bytes.lines {
            reply = line
            break
        }
        let decoded = try JSONDecoder().decode(GizmoValueV2.self, from: Data(try XCTUnwrap(reply).utf8))
        XCTAssertEqual(decoded["id"], .number(9))
        XCTAssertEqual(decoded["result"], .object([:]))

        // stdin EOF ends the session cleanly: exit 0, nothing but protocol on stdout.
        try run.stdin.fileHandleForWriting.close()
        let status = try await waitForExit(run.process)
        XCTAssertEqual(status, 0)
        XCTAssertEqual(run.stdout.fileHandleForReading.readDataToEndOfFile(), Data())
    }

    func testReportsWhenGizmateIsNotRunning() async throws {
        let run = try launch(["mcp", "--socket", FileManager.default.temporaryDirectory.appendingPathComponent("absent.sock").path])
        let status = try await waitForExit(run.process)
        XCTAssertEqual(status, 1)
        let message = String(data: run.stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertTrue(message.contains("Gizmate is not running"), message)
        XCTAssertEqual(run.stdout.fileHandleForReading.readDataToEndOfFile(), Data(), "stdout stays clean")
    }

    func testDefaultSocketFollowsTheDataRootOverride() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("root-\(UUID().uuidString.prefix(6))").path
        let run = try launch(["mcp"], environment: ["GIZMATE_DATA_ROOT": root, "HOME": NSHomeDirectory()])
        _ = try await waitForExit(run.process)
        let message = String(data: run.stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertTrue(message.contains(root + "/mcp.sock"), message)
    }

    /// `gizmo setup` is what the Home page tells an agent to run. It must
    /// name its own absolute path in every registration it prints.
    func testSetupPrintsRegistrationForEveryHarness() async throws {
        let run = try launch(["setup"])
        let status = try await waitForExit(run.process)
        XCTAssertEqual(status, 0)
        let out = String(data: run.stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let shim = try self.shim.path
        XCTAssertTrue(out.contains("claude mcp add --scope user gizmate -- \"\(shim)\" mcp"), out)
        XCTAssertTrue(out.contains("codex mcp add gizmate -- \"\(shim)\" mcp"), out)
        XCTAssertTrue(out.contains(#""mcpServers""#), out)
        XCTAssertTrue(out.contains("capabilities_list"), "tells the agent where the workflow is")
        XCTAssertEqual(run.stderr.fileHandleForReading.readDataToEndOfFile(), Data())
    }

    func testSetupCarriesAnExplicitSocketIntoEveryCommand() async throws {
        let run = try launch(["setup", "--socket", "/tmp/g/mcp.sock"])
        _ = try await waitForExit(run.process)
        let out = String(data: run.stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(out.components(separatedBy: "mcp --socket /tmp/g/mcp.sock").count - 1, 2, "both CLI commands carry it")
        XCTAssertTrue(out.contains(#"["mcp","--socket","/tmp/g/mcp.sock"]"#), out)
    }

    func testUsageErrorsExitTwoOnStderr() async throws {
        let run = try launch(["mcp", "--socket"])
        let status = try await waitForExit(run.process)
        XCTAssertEqual(status, 2)
        let usage = String(data: run.stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertTrue(usage.contains("usage: gizmo setup"), usage)
        XCTAssertEqual(run.stdout.fileHandleForReading.readDataToEndOfFile(), Data())
    }
}
