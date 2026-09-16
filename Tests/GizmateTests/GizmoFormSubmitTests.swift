import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 8, N4: the guide said "Forms submit explicitly" while a
/// control bound to state wrote on every keystroke. The promise is kept: a
/// form's controls hold their edits until its button, which writes them and
/// then runs the form's action; a control outside a form writes as edited.
@MainActor
final class GizmoFormSubmitTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-form-submit-\(UUID().uuidString)"))
    }

    private let textControl = GizmoControlV2(id: "text", kind: .textarea, binding: .init(source: .state, path: ["text"]))
    private let flagControl = GizmoControlV2(id: "flag", kind: .toggle, binding: .init(source: .state, path: ["flag"]))

    private func scratchpad(actions: [GizmoActionV2] = []) -> (GizmoManifestV2, GizmoViewV2) {
        let form = GizmoViewV2(id: "form", component: "form", actions: actions, controls: [textControl, flagControl])
        var manifest = GizmoManifestV2(id: "user.scratchpad", revision: "1", name: "Scratchpad", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "source", type: .text)], outputs: [.init(name: "answer", type: .text)],
                               execution: .init(runtime: .prompt, instruction: "Echo"))])
        manifest.experience = .app
        manifest.state = .init(defaultValue: .object(["text": .string("initial"), "flag": .bool(false)]))
        manifest.views = [form]
        return (manifest, form)
    }

    private func model(_ manifest: GizmoManifestV2, in directory: URL) throws -> GizmoSurfaceModel {
        let platform = GizmoPlatform(root: directory)
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        platform.promptExecutor = { context in .init(outputs: ["answer": context.inputs["source"] ?? .null]) }
        return GizmoSurfaceModel(platform: platform, manifest: manifest)
    }

    func testAFormHoldsItsEditsUntilSave() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (manifest, form) = scratchpad()
        let model = try model(manifest, in: directory)
        XCTAssertTrue(GizmoSurfaceModel.formNeedsSaveButton(form), "state-bound controls and no action: a Save button")

        model.edit(textControl, text: "draft", holdsUntilSubmit: true)
        model.set(flagControl.binding!, to: .bool(true), holdsUntilSubmit: true)
        XCTAssertEqual(model.state?.value["text"], .string("initial"), "nothing written while typing")
        XCTAssertEqual(model.state?.value["flag"], .bool(false))
        XCTAssertEqual(model.editorText(textControl), "draft", "the field keeps what was typed")
        XCTAssertEqual(model.displayValue(flagControl.binding!), .bool(true), "the toggle shows the held switch")
        XCTAssertTrue(model.holdsStateEdits(in: form))

        model.submit(form, action: nil)
        XCTAssertEqual(model.state?.value["text"], .string("draft"))
        XCTAssertEqual(model.state?.value["flag"], .bool(true))
        XCTAssertFalse(model.holdsStateEdits(in: form))
        XCTAssertEqual(model.editorText(textControl), "draft", "read back from state once written")
    }

    func testAControlOutsideAFormWritesAsEdited() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (manifest, _) = scratchpad()
        let model = try model(manifest, in: directory)
        model.edit(textControl, text: "live")
        XCTAssertEqual(model.state?.value["text"], .string("live"))
        model.set(flagControl.binding!, to: .bool(true))
        XCTAssertEqual(model.state?.value["flag"], .bool(true))
    }

    func testAFormsSubmitActionRunsWithWhatItJustWrote() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let submit = GizmoActionV2(id: "submit", event: "submit", operation: "run", inputs: ["source": .init(source: .state, path: ["text"])])
        let (manifest, form) = scratchpad(actions: [submit])
        let model = try model(manifest, in: directory)
        XCTAssertFalse(GizmoSurfaceModel.formNeedsSaveButton(form), "the action's button is the form's button")

        model.edit(textControl, text: "sent", holdsUntilSubmit: true)
        model.submit(form, action: submit)
        await model.waitForIdle()
        XCTAssertNil(model.error)
        XCTAssertEqual(model.state?.value["text"], .string("sent"), "written before the run")
        let run = try XCTUnwrap(model.operationRuns["run"])
        XCTAssertEqual(try model.platform.artifacts.value(XCTUnwrap(run.outputs["answer"])), .string("sent"), "the operation saw the written state")
    }

    /// tester1 round 15 N1: an agent could not tell what a form's button
    /// says, and config.label, which the guide named, was refused on a form.
    func testAFormsOneButtonReadsItsConfigLabel() {
        let submit = GizmoActionV2(id: "update_city", event: "submit", operation: "run")
        var form = GizmoViewV2(id: "form", component: "form", controls: [textControl])
        XCTAssertEqual(GizmoSurfaceActions.title(of: nil, in: form), "Save")
        form.actions = [submit]
        XCTAssertEqual(GizmoSurfaceActions.title(of: submit, in: form), "Update City", "an action reads its id as words")
        form.config = ["label": .string("Update")]
        XCTAssertEqual(GizmoSurfaceActions.title(of: submit, in: form), "Update")
        form.actions = []
        XCTAssertEqual(GizmoSurfaceActions.title(of: nil, in: form), "Update", "the Save button too")

        let search = GizmoActionV2(id: "search", event: "submit", operation: "run")
        form.actions = [submit, search]
        XCTAssertEqual([submit, search].map { GizmoSurfaceActions.title(of: $0, in: form) }, ["Update City", "Search"], "two buttons are not both the one label")
        let card = GizmoViewV2(id: "card", component: "card", actions: [.init(id: "open_link", event: "click", operation: "run")], config: ["label": .string("Ignored")])
        XCTAssertEqual(GizmoSurfaceActions.title(of: card.actions[0], in: card), "Open Link", "config.label names a form's button, not a card's")
    }

    func testTheGuideSaysWhatAFormDoes() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("Forms submit explicitly: a control in a form holds what the person edits until the form's button"))
        XCTAssertTrue(guide.contains("a control in a stack or card writes state as the person edits it"))
        XCTAssertTrue(guide.contains("A textarea shows up to five lines and scrolls beyond"))
        let form = GizmoComponentCatalog.components.first { $0.id == "form" }
        XCTAssertTrue(form?.summary.contains("Edits are held until the form's button") == true)
    }
}
