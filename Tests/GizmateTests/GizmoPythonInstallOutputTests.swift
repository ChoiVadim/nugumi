import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 10 N5: a first run's refusal started with uv's "Downloading
/// pillow-heif (4.1MiB)" above the one sentence the script wrote for the
/// person. A fake uv stands in: `sync` prints install progress, `run` prints
/// the script's sentence, and every call is recorded.
@MainActor
final class GizmoPythonInstallOutputTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var environments: URL!
    private var calls: URL { directory.appendingPathComponent("calls") }

    override func setUpWithError() throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("python-install-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory.appendingPathComponent("Platform"))
        environments = platform.pythonEnvironments
    }

    override func tearDown() { if let directory { try? FileManager.default.removeItem(at: directory) } }

    private func fakeUV(sync: String, run: String) throws -> URL {
        let executable = directory.appendingPathComponent("fake-uv")
        let body = """
        #!/bin/sh
        echo "$*" >> \(String(reflecting: calls.path))
        case "$1" in
          sync) \(sync) ;;
          run) \(run) ;;
        esac
        """
        try Data(body.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return executable
    }

    private func install(_ script: String) throws -> String {
        let manifest = GizmoManifestV2(id: "stranger.rename", revision: "1", name: "Rename", origin: .user, operations: [
            .init(id: "run", outputs: [.init(name: "result", type: .text)], execution: .init(runtime: .python, entry: "main.py")),
        ])
        _ = try platform.packages.save(try platform.packages.stage(manifest, files: ["main.py": Data(script.utf8)]).id)
        return manifest.id
    }

    private let header = "# /// script\n# dependencies = [\"pillow-heif\"]\n# ///\nimport sys\n"
    private let progress = #"echo "Downloading pillow-heif (4.1MiB)" >&2; echo " Downloaded pillow-heif" >&2; echo "Installed 2 packages in 5ms" >&2"#
    private let refusal = #"echo "None of the selected files is a photo: select photos in Finder and try again." >&2; exit 1"#

    private func failure(_ id: String) async -> String {
        do { _ = try await platform.run(gizmoID: id, scope: .init(capabilities: ["execution.trusted-local"])); return "no error" }
        catch { return error.localizedDescription }
    }

    func testTheRefusalIsWhatTheScriptWroteAndSaysHowLongTheInstallTook() async throws {
        let uv = try fakeUV(sync: progress + "; sleep 1.2", run: refusal)
        platform.pythonExecutor = { try await GizmoPythonExecutor.execute($0, uv: uv, environments: self.environments, environment: [:]) }
        let id = try install(header)
        let message = await failure(id)
        // The seconds are the wall clock's, so only their place is fixed.
        XCTAssertTrue(message.hasPrefix("Installing the script's Python environment took "), message)
        XCTAssertTrue(message.hasSuffix(" s, and then the script exited with status 1.\nNone of the selected files is a photo: select photos in Finder and try again."), message)
        XCTAssertFalse(message.contains("Downloading"), message)
        let invoked = try String(contentsOf: calls, encoding: .utf8).split(separator: "\n").map { $0.split(separator: " ").prefix(3).joined(separator: " ") }
        XCTAssertEqual(invoked.count, 2)
        XCTAssertEqual(invoked.first, "sync --active --script", "the environment is installed on its own: \(invoked)")
        XCTAssertEqual(invoked.last, "run --quiet --no-project", "then the script runs with uv quiet")
    }

    func testAQuickInstallLeavesTheRefusalAsItWasAndTheProgressStaysInTheLogs() async throws {
        var uv = try fakeUV(sync: progress, run: refusal)
        platform.pythonExecutor = { try await GizmoPythonExecutor.execute($0, uv: uv, environments: self.environments, environment: [:]) }
        let id = try install(header)
        let message = await failure(id)
        XCTAssertEqual(message, "Script exited with status 1.\nNone of the selected files is a photo: select photos in Finder and try again.")

        uv = try fakeUV(sync: progress, run: #"echo "renamed 3" ; printf '{"outputs": {"result": "done"}}' > "$GIZMO_RESULT_FILE""#)
        let run = try await platform.run(gizmoID: id, scope: .init(capabilities: ["execution.trusted-local"]))
        let logs = platform.logs[run.id] ?? ""
        XCTAssertTrue(logs.contains("Downloading pillow-heif (4.1MiB)"), logs)
        XCTAssertTrue(logs.hasSuffix("renamed 3\n"), logs)
    }

    func testAScriptWithoutAHeaderIsNeverSyncedAndAFailedInstallSaysSo() async throws {
        var uv = try fakeUV(sync: #"echo "error: does not contain a PEP 723 metadata tag" >&2; exit 2"#, run: refusal)
        platform.pythonExecutor = { try await GizmoPythonExecutor.execute($0, uv: uv, environments: self.environments, environment: [:]) }
        let plain = try install("import sys\n")
        let message = await failure(plain)
        XCTAssertEqual(message, "Script exited with status 1.\nNone of the selected files is a photo: select photos in Finder and try again.")
        XCTAssertFalse(try String(contentsOf: calls, encoding: .utf8).contains("sync"), "uv refuses to sync a script without a header")

        uv = try fakeUV(sync: #"echo "error: No solution found when resolving script dependencies: pillow-heif==99 was not found" >&2; exit 1"#, run: refusal)
        var manifest = try platform.package("stranger.rename").manifest
        manifest.revision = "2"
        _ = try platform.packages.save(try platform.packages.stage(manifest, files: ["main.py": Data(header.utf8)]).id)
        let unresolved = await failure(manifest.id)
        XCTAssertEqual(unresolved, "uv could not install what the script's PEP 723 header asks for (uv exited with status 1).\nerror: No solution found when resolving script dependencies: pillow-heif==99 was not found")
    }
}
