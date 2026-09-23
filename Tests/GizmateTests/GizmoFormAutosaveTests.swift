import Foundation
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// A page edited in place saves the way a note does: no button, a moment
/// after the typing stops, and at once when the form goes away
/// (2026-09-23, the Notion resident).
@MainActor
final class GizmoFormAutosaveTests: XCTestCase {
    private let body = GizmoViewBindingV2(source: .state, path: ["body"])

    private func setup() throws -> (GizmoSurfaceModel, GizmoViewV2, URL) {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let form = GizmoViewV2(id: "page", component: "form",
                               controls: [.init(id: "body", kind: .textarea, label: "Body", binding: body)],
                               config: ["autosave": .bool(true)])
        let manifest = GizmoManifestV2(id: "user.page", revision: "1", name: "Page", origin: .user, experience: .app,
                                       views: [form], state: .init(defaultValue: .object(["body": .string("")])))
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest), "autosave is a form's config key")
        let model = GizmoSurfaceModel(platform: GizmoPlatform(root: directory), manifest: manifest, initialRun: nil)
        return (model, form, directory)
    }

    func testItSavesAfterTheTypingStops() async throws {
        let (model, form, directory) = try setup()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertTrue(GizmoSurfaceModel.autosaves(form))
        model.edit(form.controls[0], text: "draft", holdsUntilSubmit: true)
        XCTAssertEqual(model.value(body), .string(""), "held while the person types")
        model.scheduleAutosave(form, after: 0.05)
        model.edit(form.controls[0], text: "draft two", holdsUntilSubmit: true)
        model.scheduleAutosave(form, after: 0.05)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(model.value(body), .string("draft two"), "one save, of the latest text")
        XCTAssertFalse(model.holdsStateEdits(in: form))
    }

    /// Back pressed inside the second after typing ran before the save and
    /// cleared the page it was going to (tester2, 2026-09-23): any action a
    /// person starts saves what is waiting first.
    func testAnActionSavesWhatIsWaitingFirst() throws {
        let (model, form, directory) = try setup()
        defer { try? FileManager.default.removeItem(at: directory) }
        model.edit(form.controls[0], text: "before back", holdsUntilSubmit: true)
        model.scheduleAutosave(form, after: 60)
        model.run("back")
        XCTAssertEqual(model.value(body), .string("before back"))
        XCTAssertFalse(model.holdsStateEdits(in: form))
    }

    func testLeavingSavesAtOnce() throws {
        let (model, form, directory) = try setup()
        defer { try? FileManager.default.removeItem(at: directory) }
        model.edit(form.controls[0], text: "closing", holdsUntilSubmit: true)
        model.scheduleAutosave(form, after: 60)
        model.saveNow(form)
        XCTAssertEqual(model.value(body), .string("closing"))
    }
}
