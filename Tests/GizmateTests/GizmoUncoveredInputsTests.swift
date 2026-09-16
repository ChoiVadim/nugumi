import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 8, N3: a resident drew its first operation's inputs as an
/// empty field above its views although an action supplied them (the
/// scratchpad's form) or the clipboard trigger filled them (a URL watcher's
/// `text`), with no Run button to go with the field. A field is drawn only
/// for an input nothing in the manifest supplies.
@MainActor
final class GizmoUncoveredInputsTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-uncovered-\(UUID().uuidString)"))
    }

    private func app(operation: GizmoOperationV2, views: [GizmoViewV2], lifecycle: GizmoLifecycleV2? = nil) -> GizmoManifestV2 {
        var manifest = GizmoManifestV2(id: "user.resident", revision: "1", name: "Resident", origin: .user, operations: [operation])
        manifest.experience = .app
        manifest.views = views
        manifest.lifecycle = lifecycle
        return manifest
    }

    func testAnInputAnActionSuppliesGetsNoField() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let save = GizmoOperationV2(id: "save", inputs: [.init(name: "scratchpad", type: .text), .init(name: "tag", type: .text)],
                                    execution: .init(runtime: .python, entry: "main.py"))
        let manifest = app(operation: save, views: [
            .init(id: "form", component: "form",
                  actions: [.init(id: "submit", event: "submit", operation: "save",
                                  inputs: ["scratchpad": .init(source: .state, path: ["text"])])],
                  controls: [.init(id: "text", kind: .textarea, binding: .init(source: .state, path: ["text"]))]),
        ])
        let model = GizmoSurfaceModel(platform: platform, manifest: manifest)
        XCTAssertEqual(model.uncoveredInputs(save).map(\.name), ["tag"], "the action fills scratchpad; only tag is nobody's")
    }

    func testTheInputsAClipboardChangeFillsGetNoField() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let record = GizmoOperationV2(id: "record", inputs: [.init(name: "text", type: .text), .init(name: "changeCount", type: .number), .init(name: "note", type: .text)],
                                      execution: .init(runtime: .python, entry: "main.py"))
        let watching = app(operation: record, views: [.init(id: "list", component: "list", bindings: ["items": .init(source: .state, path: ["copies"])])],
                           lifecycle: .init(onClipboardChange: "record"))
        XCTAssertEqual(GizmoSurfaceModel(platform: platform, manifest: watching).uncoveredInputs(record).map(\.name), ["note"],
                       "text and changeCount are filled per copy; note is nobody's")
        let notWatching = app(operation: record, views: watching.views, lifecycle: nil)
        XCTAssertEqual(GizmoSurfaceModel(platform: platform, manifest: notWatching).uncoveredInputs(record).map(\.name), ["text", "changeCount", "note"],
                       "without the trigger nothing fills them")
    }

    /// tester1 round 12, N6: the guide said an acquired input is acquired
    /// whichever surface runs it, and the kit rule said a resident draws it
    /// as a field. A resident draws none; a tool's run card keeps its field.
    func testAResidentsAcquiredInputGetsNoField() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let read = GizmoOperationV2(id: "read", inputs: [.init(name: "folder", type: .file, acquisition: ["finderSelection"]), .init(name: "note", type: .text)],
                                    execution: .init(runtime: .python, entry: "main.py"))
        let resident = app(operation: read, views: [.init(id: "list", component: "list", bindings: ["items": .init(source: .state, path: ["commits"])])],
                           lifecycle: .init(onMount: "read"))
        XCTAssertEqual(GizmoSurfaceModel(platform: platform, manifest: resident).uncoveredInputs(read).map(\.name), ["note"],
                       "the Mac acquires folder when read runs; note is nobody's")
        var tool = resident
        tool.experience = .tool
        XCTAssertEqual(GizmoSurfaceModel(platform: platform, manifest: tool).uncoveredInputs(read).map(\.name), ["folder", "note"],
                       "a tool's run card offers the field beside the acquisition")
    }

    func testAnActionOnAnotherOperationCoversNothingHere() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let run = GizmoOperationV2(id: "run", inputs: [.init(name: "source", type: .text)], execution: .init(runtime: .prompt, instruction: "x"))
        let manifest = app(operation: run, views: [
            .init(id: "button", component: "button", actions: [.init(id: "go", event: "click", operation: "other", inputs: ["source": .init(source: .constant, value: .string("x"))])]),
        ])
        XCTAssertEqual(GizmoSurfaceModel(platform: platform, manifest: manifest).uncoveredInputs(run).map(\.name), ["source"])
    }
}
