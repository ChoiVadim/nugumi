import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 15, request 5: "save the selected images to a dated folder
/// on my Desktop" made the folder and could not show it: delivery.reveal
/// took a file input only, a file output must be under the workspace, and
/// operations never chain. An output may now carry delivery reveal.
@MainActor
final class GizmoRevealDeliveryTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!
    private var shown: [URL] = []

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("reveal-delivery-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory)
        host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        platform.nativeExecutors["delivery.reveal"] = { [weak self] context in try GizmoNativeExecutors.reveal(context) { self?.shown += $0 } }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func saver(output: GizmoPortV2) -> GizmoManifestV2 {
        .init(id: "stranger.save-images", revision: "1", name: "Save images", origin: .user,
              operations: [.init(id: "save", outputs: [output], execution: .init(runtime: .python, entry: "main.py"))])
    }

    /// `producing` is given the run's workspace, where a file output must be.
    private func run(_ manifest: GizmoManifestV2, producing value: @escaping (URL) throws -> GizmoValueV2) async throws -> GizmoValueV2 {
        platform.pythonExecutor = { context in .init(outputs: [context.operation.outputs[0].name: try value(context.workspace)]) }
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object(["main.py": .string("print()")])]), sessionID: "mcp")
        let draftID = try XCTUnwrap(staged["draftID"]?.stringValue)
        return try await host.handle("gizmos.run", params: .object(["gizmoID": .string(manifest.id), "draftID": .string(draftID), "operationID": .string("save")]), sessionID: "mcp")
    }

    func testATextOutputHoldingAFolderPathIsShownInFinderInTheSameRun() async throws {
        let folder = directory.appendingPathComponent("Desktop/2026-09-17")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let reply = try await run(saver(output: .init(name: "folder", type: .text, delivery: .reveal))) { _ in .string(folder.path) }
        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"))
        XCTAssertEqual(shown.map(\.path), [folder.path])
        XCTAssertEqual(reply["deliveries"], .array([.object(["output": .string("folder"), "delivery": .string("reveal"), "delivered": .bool(true), "path": .string(folder.path)])]))
    }

    func testAFileOutputIsShownAtItsPathAndAMissingPathFailsTheRun() async throws {
        let reply = try await run(saver(output: .init(name: "picture", type: .image, delivery: .reveal))) { workspace in
            let made = workspace.appendingPathComponent("made.png")
            try Data("png".utf8).write(to: made)
            return .object(["path": .string(made.path)])
        }
        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"))
        XCTAssertEqual(shown.count, 1)
        XCTAssertTrue(shown[0].lastPathComponent.hasSuffix("made.png"), shown[0].path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: shown[0].path), "shown where Gizmate keeps it, not in the workspace the run threw away: \(shown[0].path)")
        XCTAssertFalse(shown[0].path.contains("/Workspaces/"), shown[0].path)

        do {
            _ = try await run(saver(output: .init(name: "folder", type: .text, delivery: .reveal))) { _ in .string("~/nowhere/2026-09-17") }
            XCTFail("a path that does not exist cannot be shown")
        } catch {
            XCTAssertEqual(MCPSession.errorText(error), "~/nowhere/2026-09-17 is not a file or folder on this Mac, so there is nothing to show in Finder.")
        }
    }

    func testRevealTakesAFileValueOrOnePathAndNothingElse() {
        for type in [GizmoDataTypeV2.file, .image, .audio, .video, .text] {
            XCTAssertNoThrow(try saver(output: .init(name: "out", type: type, delivery: .reveal)).validate(), type.rawValue)
        }
        XCTAssertThrowsError(try saver(output: .init(name: "count", type: .number, delivery: .reveal)).validate()) { error in
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.message, "delivery reveal takes one file, image, audio or video value, or one text holding the path of a file or folder; output \"count\" is number")
        }
        XCTAssertThrowsError(try saver(output: .init(name: "files", type: .file, multiple: true, delivery: .reveal)).validate()) { error in
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.message, "delivery reveal takes one file, image, audio or video value, or one text holding the path of a file or folder; output \"files\" is multiple file")
        }
        // The other deliveries still take text alone.
        XCTAssertThrowsError(try saver(output: .init(name: "out", type: .file, delivery: .clipboard)).validate()) { error in
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.message, "delivery clipboard takes one text, markdown or image value; output \"out\" is file")
        }
        XCTAssertEqual(GizmoPlatform.capability(of: .reveal), "delivery.reveal")
        XCTAssertEqual(GizmoPlatform.executionCapabilities(saver(output: .init(name: "folder", type: .text, delivery: .reveal)).operations[0]), ["execution.trusted-local", "delivery.reveal"])
    }

    /// A native name on a python operation is refused with the delivery
    /// form, and for reveal that form names the file or path output.
    func testAMisplacedRevealNamesTheOutputToPutItOn() {
        var manifest = saver(output: .init(name: "folder", type: .text))
        manifest.operations[0].capabilities = ["delivery.reveal"]
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest)) { error in
            XCTAssertEqual(error.localizedDescription, "operation \"save\" runs python, and capabilities names delivery.reveal, which only a native operation performs, so this operation would never do it. To send this operation's file or path there, put it in delivery on the output port: {\"name\": \"folder\", \"type\": \"text\", \"delivery\": \"reveal\"}, and remove delivery.reveal from capabilities. Call gizmos_stage again.")
        }
    }

    func testTheGuideAndTheScanSaySo() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("A file, image, audio or video output, or a text output holding the path of a file or folder on this Mac, may carry delivery reveal: the run shows it in Finder, selected in its folder (a file output where Gizmate keeps it, a text path where the script wrote it)"))
        XCTAssertTrue(guide.contains("delivery.reveal one input named file, a file value or a text path"))
        XCTAssertTrue(GizmoScriptScan.needs.contains { $0.says == "showing a file or folder in Finder is delivery reveal on a file output, or on a text output holding its path" })
    }
}
