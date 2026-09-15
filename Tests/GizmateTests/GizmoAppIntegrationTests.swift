import XCTest
import AppKit
@testable import Gizmate
import GizmateToolAgentCore

@MainActor
final class GizmoAppIntegrationTests: XCTestCase {
    private func temporary() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testPermissionTracksScriptBytesInSameDraftRevision() throws {
        let root = try temporary()
        let store = GizmoPackageStore(root: root)
        let manifest = GizmoManifestV2(id: "test.script", revision: "1", name: "Script", origin: .user,
            operations: [.init(id: "run", execution: .init(runtime: .python, entry: "main.py"))])
        let first = try store.stage(manifest, files: ["main.py": Data("print(1)".utf8)])
        let second = try store.stage(manifest, files: ["main.py": Data("print(2)".utf8)])
        let a = GizmoPackageSnapshot(manifest: manifest, directory: first.directory)
        let b = GizmoPackageSnapshot(manifest: manifest, directory: second.directory)
        XCTAssertNotEqual(try GizmoPackagePermission.file(a, root: root), try GizmoPackagePermission.file(b, root: root))
        let permission = try GizmoPackagePermission.file(a, root: root)
        let installed = try store.save(first.id)
        XCTAssertEqual(permission, try GizmoPackagePermission.file(installed, root: root))
    }

    func testAgentFilesResolveRelativeOnlyInsideExactWorkspace() throws {
        let root = try temporary()
        let workspace = try GizmoDisk.ensure(root.appendingPathComponent("agent"))
        let destination = try GizmoDisk.ensure(root.appendingPathComponent("run"))
        let outside = root.appendingPathComponent("outside.txt")
        try Data("private".utf8).write(to: outside)
        try Data("report".utf8).write(to: workspace.appendingPathComponent("report.txt"))
        let value = try GizmateApp.copyAgentResult(.object(["path": .string("report.txt")]), type: .file,
            multiple: false, roots: [workspace], destination: destination, relativeRoot: workspace)
        let file = try XCTUnwrap(value["path"]?.stringValue)
        XCTAssertTrue(GizmoDisk.contained(URL(fileURLWithPath: file), in: destination))
        XCTAssertEqual(try String(contentsOfFile: file), "report")
        XCTAssertThrowsError(try GizmateApp.copyAgentResult(.object(["path": .string("../outside.txt")]), type: .file,
            multiple: false, roots: [root], destination: destination, relativeRoot: workspace))
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("link.txt"), withDestinationURL: outside)
        XCTAssertThrowsError(try GizmateApp.copyAgentResult(.object(["path": .string("link.txt")]), type: .file,
            multiple: false, roots: [workspace], destination: destination, relativeRoot: workspace))
    }

    func testNestedImageAttachmentsAreNormalized() throws {
        let root = try temporary()
        let image = NSImage(size: .init(width: 3200, height: 100))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 3200, height: 100).fill()
        image.unlockFocus()
        let file = root.appendingPathComponent("wide.tiff")
        try XCTUnwrap(image.tiffRepresentation).write(to: file)
        let table = GizmoTableValueV2(columns: [.init(name: "picture", type: .image)],
            rows: [.init(id: "one", values: ["picture": .object(["path": .string(file.path)])])])
        let attachments = try GizmateApp.agentImageAttachments(["table": try .init(encoding: table)],
            operations: [.init(name: "table", type: .table)], roots: [root])
        XCTAssertEqual(attachments.count, 1)
        XCTAssertEqual(attachments.first?.mimeType, "image/jpeg")
        let encoded = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(attachments.first?.dataBase64)))
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: encoded))
        XCTAssertLessThanOrEqual(decoded.pixelsWide, 2048)
    }
}
