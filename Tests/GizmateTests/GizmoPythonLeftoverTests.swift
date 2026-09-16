import Darwin
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 6 N4: a python operation's detached `sleep 15; echo
/// survived` outlived its run, its timeout and its gizmo, untracked. The
/// obvious workaround for a timer, so a stranger's agent will ship it.
@MainActor
final class GizmoPythonLeftoverTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!

    override func setUpWithError() throws {
        let uv = ["/opt/homebrew/bin/uv", NSHomeDirectory() + "/.local/bin/uv"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let uv else { throw XCTSkip("uv is required for the Python integration test") }
        guard FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/python3") else { throw XCTSkip("Local Python is required for this offline test") }
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-leftovers-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory)
        platform.authorize = { _, _ in true }
        let home = directory!
        let environments = platform.pythonEnvironments
        platform.pythonExecutor = { context in
            try await GizmoPythonExecutor.execute(context, uv: URL(fileURLWithPath: uv), environments: environments, environment: [
                "PATH": "/opt/homebrew/bin:/usr/bin:/bin", "HOME": home.path,
                "UV_CACHE_DIR": home.appendingPathComponent("cache").path,
                "UV_PYTHON": "/opt/homebrew/bin/python3", "UV_PYTHON_DOWNLOADS": "never",
            ])
        }
    }

    override func tearDown() { if let directory { try? FileManager.default.removeItem(at: directory) } }

    /// Spawns `sleep 600` three ways: a plain child, a child in its own
    /// session (Python's detach idiom), and a shell's background job whose
    /// shell exits at once. Writes their pids, then exits with `status`.
    private func spawner(status: Int) throws -> (id: String, pidFile: URL) {
        let pidFile = directory.appendingPathComponent("pids-\(status).txt")
        let script = """
        import json, os, pathlib, subprocess, time
        plain = subprocess.Popen(["sleep", "600"])
        detached = subprocess.Popen(["sleep", "600"], start_new_session=True)
        shell = subprocess.Popen(["/bin/sh", "-c", "sleep 600 & echo $!"], stdout=subprocess.PIPE, text=True)
        orphan = int(shell.stdout.readline())
        shell.wait()
        pathlib.Path(\(String(reflecting: pidFile.path))).write_text(" ".join(str(p) for p in [plain.pid, detached.pid, orphan]))
        pathlib.Path(os.environ["GIZMO_RESULT_FILE"]).write_text(json.dumps({"outputs": {"result": "started"}}))
        raise SystemExit(\(status))
        """
        let id = "stranger.spawner\(status)"
        let manifest = GizmoManifestV2(id: id, revision: "1", name: "Spawner", origin: .user, operations: [
            .init(id: "run", outputs: [.init(name: "result", type: .text)], execution: .init(runtime: .python, entry: "main.py")),
        ])
        _ = try platform.packages.save(try platform.packages.stage(manifest, files: ["main.py": Data(script.utf8)]).id)
        return (id, pidFile)
    }

    private func assertGone(_ pidFile: URL, file: StaticString = #filePath, line: UInt = #line) async throws {
        let pids = try String(contentsOf: pidFile, encoding: .utf8).split(separator: " ").compactMap { pid_t($0) }
        XCTAssertEqual(pids.count, 3, file: file, line: line)
        // launchd reaps what it inherited a moment after the kill.
        for _ in 0..<40 where pids.contains(where: { kill($0, 0) == 0 }) { try await Task.sleep(nanoseconds: 50_000_000) }
        for pid in pids where kill(pid, 0) == 0 {
            kill(pid, SIGKILL)
            XCTFail("process \(pid) outlived its run", file: file, line: line)
        }
    }

    func testNothingAScriptStartedOutlivesASucceededRun() async throws {
        let (id, pidFile) = try spawner(status: 0)
        let run = try await platform.run(gizmoID: id)
        XCTAssertEqual(run.status, .succeeded)
        try await assertGone(pidFile)
    }

    func testNothingAScriptStartedOutlivesAFailedRun() async throws {
        let (id, pidFile) = try spawner(status: 1)
        do { _ = try await platform.run(gizmoID: id); XCTFail("exit status 1 fails the run") } catch {
            XCTAssertTrue(error.localizedDescription.hasPrefix("Script exited with status 1."), error.localizedDescription)
        }
        try await assertGone(pidFile)
    }

    func testAnUnrelatedProcessStartedDuringTheRunIsLeftAlone() async throws {
        let since = Date()
        let bystander = Process()
        bystander.executableURL = URL(fileURLWithPath: "/bin/sleep")
        bystander.arguments = ["30"]
        try bystander.run()
        defer { bystander.terminate() }
        let leftovers = ToolRunner.leftoverProcesses(group: 999_999, workspace: directory.appendingPathComponent("Workspaces/nobody"), since: since)
        XCTAssertFalse(leftovers.contains(bystander.processIdentifier))
        XCTAssertFalse(leftovers.contains(getpid()))
    }
}
