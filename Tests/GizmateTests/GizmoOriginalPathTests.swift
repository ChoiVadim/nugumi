import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 3, request 4: "open the folder that contains the file I
/// selected" revealed Gizmate's own artifact folder, because a script was
/// handed a copy of the file and nothing said where the person's file was.
@MainActor
final class GizmoOriginalPathTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!
    private var original: URL!

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-original-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory.appendingPathComponent("platform"))
        host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        let documents = try GizmoDisk.ensure(directory.appendingPathComponent("Documents"))
        original = documents.appendingPathComponent("report.txt")
        try Data("quarterly".utf8).write(to: original)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func run(_ manifest: GizmoManifestV2, file: GizmoValueV2) async throws -> GizmoValueV2 {
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object(["main.py": .string("")])]), sessionID: "mcp")
        return try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string(manifest.id), "draftID": try XCTUnwrap(staged["draftID"]),
            "inputs": .object(["file": .object(["kind": .string("inline"), "value": file])]),
        ]), sessionID: "mcp")
    }

    func testAScriptGetsTheCopyAsPathAndThePersonsFileAsOriginalPath() async throws {
        var received: GizmoValueV2?
        platform.pythonExecutor = { context in
            received = context.inputs["file"]
            return .init(outputs: [:])
        }
        let manifest = GizmoManifestV2(id: "stranger.where", revision: "1", name: "Where", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "file", type: .file, acquisition: ["finderSelection", "files"])],
                               execution: .init(runtime: .python, entry: "main.py"))])
        let reply = try await run(manifest, file: .object(["path": .string(original.path)]))

        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"))
        let file = try XCTUnwrap(received)
        XCTAssertEqual(file["originalPath"], .string(original.path))
        let copy = try XCTUnwrap(file["path"]?.stringValue)
        XCTAssertNotEqual(copy, original.path)
        XCTAssertTrue(copy.hasPrefix(platform.inputsRoot.path), "path is Gizmate's copy, kept beside the run: \(copy)")
        XCTAssertEqual(try String(contentsOfFile: copy, encoding: .utf8), "quarterly")
        XCTAssertEqual(file["name"], .string("report.txt"))
    }

    func testRevealShowsThePersonsFileNotGizmatesCopy() async throws {
        var shown: [URL] = []
        platform.nativeExecutors["delivery.reveal"] = { context in try GizmoNativeExecutors.reveal(context) { shown += $0 } }
        let manifest = GizmoManifestV2(id: "stranger.reveal", revision: "1", name: "Reveal", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "file", type: .file, acquisition: ["finderSelection"])],
                               outputs: [.init(name: "file", type: .file)],
                               execution: .init(runtime: .native, capability: "delivery.reveal"), capabilities: ["delivery.reveal"])])
        let reply = try await run(manifest, file: .object(["path": .string(original.path)]))

        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"))
        XCTAssertEqual(shown.map(\.path), [original.path])

        // A file a gizmo made has only its path, and that is what is shown.
        let made = directory.appendingPathComponent("made.txt")
        try Data("made".utf8).write(to: made)
        let context = GizmoExecutionContext(package: .init(manifest: manifest, directory: directory), operation: manifest.operations[0], runID: "r",
            inputs: ["file": .object(["path": .string(made.path)])], workspace: directory, scope: .init(), state: nil)
        _ = try GizmoNativeExecutors.reveal(context) { shown += $0 }
        XCTAssertEqual(shown.last?.path, made.path)

        // A file that moved away since is said plainly, not swapped for the copy.
        try FileManager.default.removeItem(at: original)
        let gone = GizmoExecutionContext(package: context.package, operation: context.operation, runID: "r",
            inputs: ["file": .object(["path": .string(made.path), "originalPath": .string(original.path)])], workspace: directory, scope: .init(), state: nil)
        XCTAssertThrowsError(try GizmoNativeExecutors.reveal(gone) { shown += $0 }) { error in
            XCTAssertEqual(error.localizedDescription, "\(original.path) no longer exists, so there is nothing to show in Finder.")
        }
    }

    func testRevealIsInTheCatalogAndFinderSelectionIsAnAcquisition() async throws {
        let catalog = try await host.handle("capabilities.list", params: .object([:]), sessionID: "mcp")
        XCTAssertEqual(catalog["native"]?["delivery.reveal"]?["inputs"], .array([.object(["name": .string("file"), "types": .array(["file", "image", "audio", "video", "text"].map(GizmoValueV2.string))])]))
        XCTAssertTrue(catalog["acquisitions"]?.arrayValue?.contains(.string("finderSelection")) == true)
        XCTAssertNotNil(catalog["permissions"]?["input.finderSelection"])
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("path is that copy, and originalPath is where the person's file is"))

        // A number is not a file to show; a text is, as a path (round 15, request 5).
        let wrong = GizmoManifestV2(id: "stranger.wrong", revision: "1", name: "Wrong", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "file", type: .number)],
                               execution: .init(runtime: .native, capability: "delivery.reveal"), capabilities: ["delivery.reveal"])])
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(wrong)) { error in
            XCTAssertEqual(error.localizedDescription, "operation \"run\": input \"file\" of delivery.reveal is file or image or audio or video or text, not number")
        }
    }
}
