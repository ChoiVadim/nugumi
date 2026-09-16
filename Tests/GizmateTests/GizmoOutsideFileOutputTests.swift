import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 8 N6: a zip written to the Desktop and returned as a file
/// output failed with "The result file is outside this run's allowed files."
@MainActor
final class GizmoOutsideFileOutputTests: XCTestCase {
    func testAFileOutputOutsideTheWorkspaceNamesTheOutputThePathAndTheFix() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("outside-output-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory.appendingPathComponent("platform"))
        let desktop = directory.appendingPathComponent("Desktop/images.zip")
        try GizmoDisk.ensure(desktop.deletingLastPathComponent())
        try Data("zip".utf8).write(to: desktop)
        let manifest = GizmoManifestV2(id: "stranger.zip", revision: "1", name: "Zip", origin: .user,
            operations: [.init(id: "compress", outputs: [.init(name: "zip", type: .file)], execution: .init(runtime: .python, entry: "main.py"))])
        let draft = try platform.packages.stage(manifest, files: ["main.py": Data("print('zip')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        platform.approvedPackageCapabilities = { _ in ["execution.trusted-local"] }
        platform.pythonExecutor = { _ in .init(outputs: ["zip": .object(["path": .string(desktop.path)])]) }
        do {
            _ = try await platform.run(gizmoID: manifest.id, operationID: "compress", inputs: [:], scope: .init(capabilities: ["execution.trusted-local"], sessionID: "mcp"))
            XCTFail("the run should fail")
        } catch {
            XCTAssertEqual(error.localizedDescription, "output \"zip\" of operation \"compress\" is a file at \(desktop.resolvingSymlinksInPath().path), outside this run's workspace, so Gizmate cannot keep it as the output. Create an output file under GIZMO_WORKSPACE and return that path. A file made for the person somewhere else (their Desktop) stays where the script wrote it; return its path in a text output instead.")
        }
    }
}
