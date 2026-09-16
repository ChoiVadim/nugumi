import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 5 N8, N10, N11: three small things a reader trips on.
@MainActor
final class GizmoRound5CosmeticsTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-r5-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory.appendingPathComponent("platform"))
        host = GizmoHostTools(platform: platform)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    // N8: /private/tmp/… came back as /tmp/….
    func testOriginalPathIsThePathAsTheCallerWroteIt() async throws {
        let file = directory.appendingPathComponent("sample.txt")
        try Data("x".utf8).write(to: file)
        // The temporary directory is /var/folders/…, a symlink into /private/var.
        let written = file.path.hasPrefix("/private/") ? file.path : "/private" + file.path
        XCTAssertTrue(FileManager.default.fileExists(atPath: written))
        var received: GizmoValueV2?
        platform.pythonExecutor = { context in received = context.inputs["file"]; return .init(outputs: [:]) }
        let manifest = GizmoManifestV2(id: "stranger.where", revision: "1", name: "Where", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "file", type: .file)], execution: .init(runtime: .python, entry: "main.py"))])
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object(["main.py": .string("")])]), sessionID: "mcp")
        _ = try await host.handle("gizmos.run", params: .object(["gizmoID": .string(manifest.id), "draftID": try XCTUnwrap(staged["draftID"]),
            "inputs": .object(["file": .object(["kind": .string("inline"), "value": .object(["path": .string(written)])])])]), sessionID: "mcp")
        XCTAssertEqual(received?["originalPath"], .string(written))
    }

    // N11: "Draft  is not staged. Activation consumes a draft…"
    func testAnEmptyDraftIDSaysItIsEmpty() async {
        for method in ["gizmos.run", "state.read"] {
            do {
                _ = try await host.handle(method, params: .object(["gizmoID": .string("stranger.any"), "draftID": .string("")]), sessionID: "mcp")
                XCTFail(method)
            } catch {
                XCTAssertEqual(MCPSession.errorText(error), "draftID is empty. Pass the draftID gizmos_stage returned, or omit draftID for the installed gizmo.", method)
            }
        }
    }

    // N10: a reveal preview opens Finder, which "nothing is shown" denied.
    func testTheGuideSaysWhatAPreviewShows() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("nothing that needs the person or their screen is acquired and no result window or panel opens"))
        XCTAssertTrue(guide.contains("a delivery.reveal operation opens Finder on the person's screen"))
        XCTAssertFalse(guide.contains("nothing is shown"))
    }
}
