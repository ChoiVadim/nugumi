import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 11 N2: every python run created a uv environment and nothing
/// removed one: 4,130 under cache/environments-v2, and a resident ticking
/// every 10 seconds added about 340 an hour. uv keys a script's environment on
/// the script's path, and every run copies its package into a workspace of
/// its own, so no two runs ever shared one.
@MainActor
final class GizmoPythonEnvironmentTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!

    override func setUpWithError() throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("python-environments-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory.appendingPathComponent("Platform"))
        platform.authorize = { _, _ in true }
    }

    override func tearDown() { if let directory { try? FileManager.default.removeItem(at: directory) } }

    private let header = "# /// script\n# dependencies = []\n# ///\n"
    private let writesResult = "import json, os, pathlib\npathlib.Path(os.environ[\"GIZMO_RESULT_FILE\"]).write_text(json.dumps({\"outputs\": {\"result\": \"ok\"}}))\n"

    @discardableResult
    private func install(_ id: String, revision: String = "1", script: String) throws -> String {
        let manifest = GizmoManifestV2(id: id, revision: revision, name: id, origin: .user, operations: [
            .init(id: "run", outputs: [.init(name: "result", type: .text)], execution: .init(runtime: .python, entry: "main.py")),
        ])
        _ = try platform.packages.save(try platform.packages.stage(manifest, files: ["main.py": Data(script.utf8)]).id)
        return id
    }

    private func names(under root: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
            .map(\.lastPathComponent).sorted()
    }

    private func environment(for script: String) -> URL {
        platform.pythonEnvironments.appendingPathComponent(GizmoPythonEnvironments.key(script: script))
    }

    func testTheKeyIsTheHeaderAndTheUVVersionAndNothingElse() {
        let key = GizmoPythonEnvironments.key(script: header + "print(1)\n", uvVersion: "0.11.26")
        XCTAssertEqual(key.count, 16)
        XCTAssertTrue(key.allSatisfy(\.isHexDigit), key)
        XCTAssertEqual(key, GizmoPythonEnvironments.key(script: header + "print(2)\n", uvVersion: "0.11.26"), "the body does not decide the environment")
        XCTAssertNotEqual(key, GizmoPythonEnvironments.key(script: "# /// script\n# dependencies = [\"six\"]\n# ///\nprint(1)\n", uvVersion: "0.11.26"))
        XCTAssertNotEqual(key, GizmoPythonEnvironments.key(script: header + "print(1)\n", uvVersion: "0.12.0"), "a new uv gets new environments, and the old ones are pruned")
        XCTAssertEqual(GizmoPythonEnvironments.key(script: "print(1)\n", uvVersion: "0.11.26"),
                       GizmoPythonEnvironments.key(script: "import sys\n", uvVersion: "0.11.26"), "scripts without a header share one")
        XCTAssertNotEqual(key, GizmoPythonEnvironments.key(script: "print(1)\n", uvVersion: "0.11.26"))

        XCTAssertEqual(GizmoPythonEnvironments.header(of: header + "print(1)\n"), "# /// script\n# dependencies = []\n# ///")
        XCTAssertEqual(GizmoPythonEnvironments.header(of: "import os\r\n# /// script\r\n# dependencies = []\r\n# ///\r\nprint(1)\r\n"),
                       "# /// script\r\n# dependencies = []\r\n# ///\r", "found on any line, kept as it was written")
        XCTAssertNil(GizmoPythonEnvironments.header(of: "print(1)\n"))
        XCTAssertEqual(GizmoPythonEnvironments.header(of: "# /// script\n# dependencies = []\n"), "# /// script\n# dependencies = []\n",
                       "an unterminated block is still a header, so uv is the one to refuse it")
    }

    /// A fake uv records where it was told to put the environment and how.
    func testEveryRunTellsUVToUseTheEnvironmentKeyedByTheHeader() async throws {
        let calls = directory.appendingPathComponent("calls")
        let uv = directory.appendingPathComponent("fake-uv")
        let fake = """
        #!/bin/sh
        echo "$* VIRTUAL_ENV=$VIRTUAL_ENV" >> \(String(reflecting: calls.path))
        case "$1" in run) printf '{"outputs": {"result": "done"}}' > "$GIZMO_RESULT_FILE" ;; esac
        """
        try Data(fake.utf8).write(to: uv)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: uv.path)
        let environments = platform.pythonEnvironments
        platform.pythonExecutor = { try await GizmoPythonExecutor.execute($0, uv: uv, environments: environments, environment: [:]) }
        let script = header + "print(1)\n"
        let id = try install("stranger.tick", script: script)
        for _ in 0..<3 { _ = try await platform.run(gizmoID: id) }

        let lines = try String(contentsOf: calls, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 6, "a sync and a run per run: \(lines)")
        for line in lines {
            XCTAssertTrue(line.hasSuffix(" VIRTUAL_ENV=" + environment(for: script).path), line)
        }
        XCTAssertTrue(lines[0].hasPrefix("sync --active --script "), lines[0])
        XCTAssertTrue(lines[1].hasPrefix("run --quiet --no-project --active --script "),
                      "uv hands the script whatever follows its path, so --active comes before it: \(lines[1])")
    }

    /// Real uv: twenty runs of one script leave one environment, under the
    /// platform and not in uv's own cache, and deleting the gizmo removes it.
    func testTwentyRunsLeaveOneEnvironmentAndDeletingTheGizmoRemovesIt() async throws {
        let uv = ["/opt/homebrew/bin/uv", NSHomeDirectory() + "/.local/bin/uv"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let uv else { throw XCTSkip("uv is required for the Python integration test") }
        guard FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/python3") else { throw XCTSkip("Local Python is required for this offline test") }
        let home = directory!
        let environments = platform.pythonEnvironments
        platform.pythonExecutor = { context in
            try await GizmoPythonExecutor.execute(context, uv: URL(fileURLWithPath: uv), environments: environments, environment: [
                "PATH": "/opt/homebrew/bin:/usr/bin:/bin", "HOME": home.path,
                "UV_CACHE_DIR": home.appendingPathComponent("cache").path,
                "UV_PYTHON": "/opt/homebrew/bin/python3", "UV_PYTHON_DOWNLOADS": "never",
            ])
        }
        let script = header + writesResult
        let id = try install("stranger.tick", script: script)
        for _ in 0..<20 {
            let run = try await platform.run(gizmoID: id)
            XCTAssertEqual(run.status, .succeeded, run.error ?? "")
        }
        XCTAssertEqual(names(under: environments), [GizmoPythonEnvironments.key(script: script)])
        XCTAssertEqual(names(under: home.appendingPathComponent("cache/environments-v2")), [], "nothing lands in uv's path-keyed cache")

        try platform.packages.delete(id)
        XCTAssertEqual(names(under: environments), [])
    }

    /// What a live gizmo's active or retained revision, a draft, or a run in
    /// flight can ask for stays; a deleted gizmo's environment and a stray
    /// directory go. A deleted gizmo keeps its revisions for gizmos_restore,
    /// and a restored gizmo's first run rebuilds the environment.
    func testPruneKeepsWhatALivePackageADraftOrARunInFlightCanAskFor() async throws {
        let active = header + "print('active')\n"
        let retained = "# /// script\n# dependencies = [\"six\"]\n# ///\nprint('retained')\n"
        let drafted = "# /// script\n# dependencies = [\"attrs\"]\n# ///\nprint('draft')\n"
        let deleted = "# /// script\n# dependencies = [\"rich\"]\n# ///\nprint('deleted')\n"
        try install("stranger.live", revision: "1", script: retained)
        try install("stranger.live", revision: "2", script: active)
        let draft = GizmoManifestV2(id: "stranger.draft", revision: "1", name: "Draft", origin: .user, operations: [
            .init(id: "run", outputs: [.init(name: "result", type: .text)], execution: .init(runtime: .python, entry: "main.py")),
        ])
        _ = try platform.packages.stage(draft, files: ["main.py": Data(drafted.utf8)])
        try install("stranger.gone", script: deleted)
        for script in [active, retained, drafted, deleted] { _ = try GizmoDisk.ensure(environment(for: script)) }
        _ = try GizmoDisk.ensure(platform.pythonEnvironments.appendingPathComponent("0000000000000000"))

        XCTAssertEqual(platform.prunePythonEnvironments(), 1, "only the stray directory")
        XCTAssertEqual(names(under: platform.pythonEnvironments), [active, retained, drafted, deleted].map { GizmoPythonEnvironments.key(script: $0) }.sorted())

        try platform.packages.delete("stranger.gone")
        XCTAssertEqual(names(under: platform.pythonEnvironments), [active, retained, drafted].map { GizmoPythonEnvironments.key(script: $0) }.sorted(),
                       "a delete prunes, and takes the deleted gizmo's environment with it")
    }

    func testARunInFlightKeepsItsEnvironmentThroughADeleteOfItsOwnGizmo() async throws {
        let script = header + "print(1)\n"
        let id = try install("stranger.tick", script: script)
        let environment = try GizmoDisk.ensure(environment(for: script))
        let platform = platform!
        platform.pythonExecutor = { context in
            try platform.packages.delete(context.package.manifest.id)
            XCTAssertTrue(FileManager.default.fileExists(atPath: environment.path), "the run's own environment survives the delete")
            return .init(outputs: ["result": .string("ok")])
        }
        _ = try await platform.run(gizmoID: id)
        XCTAssertEqual(platform.prunePythonEnvironments(), 1, "and goes on the next prune")
    }
}
