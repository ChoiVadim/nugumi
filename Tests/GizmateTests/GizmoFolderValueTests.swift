import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 12, N5: "show the last 5 commits of this folder" could not
/// be previewed, because a file input refused a folder and called it "not a
/// readable file". A folder is a value of a file input: it enters the run as
/// itself, with isDirectory true and path and originalPath both the folder.
@MainActor
final class GizmoFolderValueTests: XCTestCase {
    private var directory: URL!
    private var folder: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!
    private var seen: [String: GizmoValueV2] = [:]

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-folder-\(UUID().uuidString)"))
        folder = try GizmoDisk.ensure(directory.appendingPathComponent("r12 repo", isDirectory: true))
        try Data("# notes".utf8).write(to: folder.appendingPathComponent("notes.md"))
        platform = GizmoPlatform(root: directory.appendingPathComponent("Platform"))
        host = GizmoHostTools(platform: platform, library: GizmoLibraryService(
            packages: platform.packages, workspace: GizmoWorkspaceStore(root: platform.root)))
        platform.promptExecutor = { [unowned self] context in
            seen = context.inputs
            let path = context.inputs["folder"]?["path"]?.stringValue ?? context.inputs["photos"]?["path"]?.stringValue ?? ""
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
            return .init(outputs: ["answer": .string(entries.sorted().joined(separator: ","))])
        }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func install(_ port: GizmoPortV2, id: String = "user.folder") throws -> GizmoManifestV2 {
        let manifest = GizmoManifestV2(id: id, revision: "1", name: "Folder", origin: .user,
            operations: [.init(id: "run", inputs: [port], outputs: [.init(name: "answer", type: .text)],
                               execution: .init(runtime: .prompt, instruction: "List"))])
        _ = try platform.packages.save(try platform.packages.stage(manifest, files: [:]).id)
        return manifest
    }

    private func mcpRun(_ gizmoID: String, _ inputs: [String: GizmoValueV2]) async throws -> GizmoValueV2 {
        try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string(gizmoID),
            "inputs": .object(inputs),
        ]), sessionID: "mcp")
    }

    private func inline(_ path: String) -> GizmoValueV2 {
        .object(["kind": .string("inline"), "value": .object(["path": .string(path)])])
    }

    func testAFileInputTakesAFolderAsItselfOverMCP() async throws {
        _ = try install(.init(name: "folder", type: .file, acquisition: ["finderSelection"]))
        let reply = try await mcpRun("user.folder", ["folder": inline(folder.path)])
        XCTAssertEqual(reply["artifacts"]?.arrayValue?.first?["value"], .string("notes.md"), "the script lists the folder's entries at path")
        let value = try XCTUnwrap(seen["folder"])
        XCTAssertEqual(value["path"], .string(folder.path), "not a copy")
        XCTAssertEqual(value["originalPath"], .string(folder.path))
        XCTAssertEqual(value["isDirectory"], .bool(true))
        XCTAssertEqual(value["name"], .string("r12 repo"))
    }

    func testAFileIsStillACopyAndAClaimedIsDirectoryOnAFileIsDropped() async throws {
        _ = try install(.init(name: "folder", type: .file))
        let file = folder.appendingPathComponent("notes.md")
        _ = try await mcpRun("user.folder", ["folder": .object(["kind": .string("inline"), "value": .object([
            "path": .string(file.path), "isDirectory": .bool(true)])])])
        let value = try XCTUnwrap(seen["folder"])
        XCTAssertNotEqual(value["path"], .string(file.path))
        XCTAssertEqual(value["originalPath"], .string(file.path))
        XCTAssertNil(value["isDirectory"], "Gizmate sets isDirectory from the disk")
    }

    func testAnImageInputRefusesAFolderAndSaysWhatTakesOne() async throws {
        _ = try install(.init(name: "photos", type: .image))
        do {
            _ = try await mcpRun("user.folder", ["photos": inline(folder.path)])
            XCTFail("an image input took a folder")
        } catch {
            XCTAssertEqual(MCPSession.errorText(error), "input \"photos\": \"\(folder.path)\" is a folder, and only a file input takes a folder; this one takes image files. Pass a file inside it, or declare the input as type file.")
        }
    }

    func testAPersonsFolderRunsAgainFromItsWindowAndARetainedOneBindsAgain() async throws {
        let definition = try install(.init(name: "folder", type: .file, acquisition: ["files"]))
        platform.acquire = { _ in throw GizmoPlatformError.execution("Unexpected reacquisition") }
        let original = try await platform.run(gizmoID: definition.id, inputs: ["folder": .inline(GizmoPresentation.fileValue(folder).1)],
                                              scope: .init(fileRoots: [folder], sessionID: "gesture:" + UUID().uuidString))
        XCTAssertEqual(original.status, .succeeded)
        let window = GizmoSurfaceModel(platform: platform, manifest: definition, initialRun: original)
        window.run()
        await window.waitForIdle()
        XCTAssertNil(window.error, "run again from the result window")

        let retained = try install(.init(name: "folder", type: .file, retain: true), id: "user.kept-folder")
        let kept = try await platform.run(gizmoID: retained.id, inputs: ["folder": .inline(.object(["path": .string(folder.path)]))],
                                          scope: .init(fileRoots: [folder], sessionID: "gesture:" + UUID().uuidString))
        let reference = try XCTUnwrap(kept.inputs["folder"]?.artifact)
        XCTAssertEqual(try platform.artifacts.value(reference)["isDirectory"], .bool(true))
        let again = try await platform.run(gizmoID: retained.id, inputs: ["folder": .artifact(reference)], scope: .init(sessionID: "home"))
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(again.outputs["answer"])), .string("notes.md"))
    }

    func testAnOutputCannotClaimAFolderToWidenALaterRun() async throws {
        let outside = try GizmoDisk.ensure(directory.appendingPathComponent("outside", isDirectory: true))
        let workspaceFile = directory.appendingPathComponent("made.txt")
        try Data("made".utf8).write(to: workspaceFile)
        let published = try platform.artifacts.publish(type: .file, value: .object(["path": .string(workspaceFile.path), "isDirectory": .bool(true)]),
            producer: .init(runID: "r", gizmoID: "user.folder", gizmoRevision: "1", outputName: "file"), fileRoots: [directory])
        XCTAssertNil(published.value["isDirectory"])
        XCTAssertEqual(GizmoPlatform.keptFolders(in: .object(["path": .string(outside.path)]), type: .file, multiple: false), [],
                       "only a recorded isDirectory names a kept folder")
        XCTAssertEqual(GizmoPresentation.fileValue(folder).1["isDirectory"], .bool(true))
    }
}
