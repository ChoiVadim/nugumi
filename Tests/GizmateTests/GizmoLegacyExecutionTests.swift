import Foundation
import AppKit
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class GizmoLegacyExecutionTests: XCTestCase {
    private func directory() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    private func context(_ directory: URL, inputs: [String: GizmoValueV2], roots: [URL] = []) -> GizmoExecutionContext {
        let operation = GizmoOperationV2(id: "run", inputs: [], outputs: [], execution: .init(runtime: .native, capability: "legacy.execute"))
        return .init(package: .init(manifest: .init(id: "legacy.test", revision: "1", name: "Legacy test", origin: .user,
            operations: [operation]), directory: directory), operation: operation, runID: "run", inputs: inputs,
            workspace: directory, scope: .init(fileRoots: roots), state: nil)
    }

    @MainActor func testSnapshotApprovalMatchesLegacyHashAndDoesNotReadNewScriptBytes() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ToolsStore(directoryURL: root, migrateLegacy: false)
        let tool = GizmateTool(name: "Script", kind: .python, input: .none, secretNames: ["TEST_TOKEN"], usesNotes: true)
        let script = "print('original')\n"
        store.save(tool, script: script)
        let captured = GizmateApp.legacyApprovalHash(tool, script: script)
        XCTAssertEqual(captured, store.approvalHash(for: tool))
        store.save(tool, script: "print('changed')\n")
        XCTAssertNotEqual(captured, store.approvalHash(for: tool))
        XCTAssertEqual(captured, GizmateApp.legacyApprovalHash(tool, script: script))
        var noSecrets = tool
        noSecrets.secretNames = []
        XCTAssertNotEqual(captured, GizmateApp.legacyApprovalHash(noSecrets, script: script))
        var noNotes = tool
        noNotes.usesNotes = false
        XCTAssertNotEqual(captured, GizmateApp.legacyApprovalHash(noNotes, script: script))
    }

    @MainActor func testAgentApprovalIncludesNotesGrant() {
        let original = GizmateTool(name: "Agent", kind: .agent, prompt: "Research this.")
        var withNotes = original
        withNotes.usesNotes = true
        XCTAssertNotEqual(GizmateApp.legacyApprovalHash(original, script: nil), GizmateApp.legacyApprovalHash(withNotes, script: nil))
    }

    @MainActor func testBoundOCRTextIsReusedWithoutInventingAnImage() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let tool = GizmateTool(name: "OCR text", input: .screenshotText)
        let bound = try GizmateApp.legacyInput(tool: tool, context: context(root, inputs: ["source": .string("Captured words")]))
        XCTAssertEqual(bound.arguments, ["Captured words"])
        XCTAssertEqual(bound.context.selection, "Captured words")
        XCTAssertNil(bound.context.screenshot)
        XCTAssertTrue(bound.images.isEmpty)
        XCTAssertThrowsError(try GizmateApp.legacyInput(tool: tool, context: context(root, inputs: [:])))
    }

    @MainActor func testBoundImagesUseOnlyAllowedFilesAndCarryActualModelBytes() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("capture.png")
        let image = NSImage(size: NSSize(width: 3200, height: 100))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 3200, height: 100).fill()
        image.unlockFocus()
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: source)
        let tool = GizmateTool(name: "Image", input: .screenshot)
        let inputs: [String: GizmoValueV2] = ["source": .object(["path": .string(source.path), "mediaType": .string("image/png")])]
        XCTAssertThrowsError(try GizmateApp.legacyInput(tool: tool, context: context(root, inputs: inputs)))
        let bound = try GizmateApp.legacyInput(tool: tool, context: context(root, inputs: inputs, roots: [root]))
        XCTAssertEqual(bound.images.first?.mediaType, "image/jpeg")
        let modelPixels = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(bound.images.first?.data)))
        XCTAssertLessThanOrEqual(modelPixels.pixelsWide, 2048)
        XCTAssertEqual(try Data(contentsOf: source), data)
        XCTAssertEqual(bound.arguments, [source.resolvingSymlinksInPath().standardizedFileURL.path])
    }

    @MainActor func testLegacySurfaceResultRetainsStableIDsAsRecord() throws {
        let tool = GizmateTool(name: "Surface", kind: .python, input: .none, output: .surface)
        let result = try GizmateApp.legacyTextResult("loading\n{\"rows\":[{\"id\":\"a\",\"title\":\"One\",\"count\":3},{\"id\":\"b\",\"title\":\"Two\"}]}\n", tool: tool)
        let rows = try XCTUnwrap(result.outputs["result"]?["rows"]?.arrayValue)
        XCTAssertEqual(rows[0]["id"], .string("a"))
        XCTAssertEqual(rows[0]["count"], .string("3"))
        XCTAssertEqual(rows[1]["id"], .string("b"))
        XCTAssertThrowsError(try GizmateApp.legacyTextResult("not JSON", tool: tool))
    }

    @MainActor func testScriptScratchResolutionAndManagedImportRejectLinksOutsideRun() throws {
        let scratch = try GizmatePaths.makeRunDirectory()
        let root = try directory()
        defer {
            try? FileManager.default.removeItem(at: scratch)
            try? FileManager.default.removeItem(at: root)
        }
        let source = scratch.appendingPathComponent("report.txt")
        try Data("report".utf8).write(to: source)
        let resolved = try GizmateApp.legacyScratchRoot(source)
        XCTAssertEqual(resolved.resolvingSymlinksInPath().standardizedFileURL, scratch.resolvingSymlinksInPath().standardizedFileURL)
        XCTAssertThrowsError(try GizmateApp.legacyScratchRoot(root.appendingPathComponent("other.txt")))
        let managed = try GizmateApp.importLegacyFiles([source], roots: [resolved], into: root)
        let copied = URL(fileURLWithPath: try XCTUnwrap(managed.first?["path"]?.stringValue))
        XCTAssertTrue(GizmoDisk.contained(copied, in: root))
        XCTAssertEqual(try String(contentsOf: copied, encoding: .utf8), "report")
        let outside = root.appendingPathComponent("outside.txt")
        try Data("private".utf8).write(to: outside)
        let link = scratch.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertThrowsError(try GizmateApp.importLegacyFiles([link], roots: [resolved], into: root))
        let linkDirectory = scratch.appendingPathComponent("escape")
        try FileManager.default.createSymbolicLink(at: linkDirectory, withDestinationURL: root)
        XCTAssertThrowsError(try GizmateApp.importLegacyFiles([linkDirectory.appendingPathComponent("outside.txt")], roots: [resolved], into: root))
        try FileManager.default.removeItem(at: scratch)
        XCTAssertEqual(try String(contentsOf: copied, encoding: .utf8), "report")
    }

    @MainActor func testFileDeliveryCopiesManagedResultUsingOriginalNameAndKeepsExistingFile() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("uuid-report.txt")
        try Data("new".utf8).write(to: source)
        let destination = try GizmoDisk.ensure(root.appendingPathComponent("Export"))
        try Data("existing".utf8).write(to: destination.appendingPathComponent("report.txt"))
        let delivered = try GizmateApp.exportLegacyFiles([.object(["path": .string(source.path), "name": .string("report.txt")])], to: destination)
        XCTAssertEqual(delivered.first?.lastPathComponent, "report-2.txt")
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "new")
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("report.txt"), encoding: .utf8), "existing")
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(delivered.first), encoding: .utf8), "new")
    }
}
