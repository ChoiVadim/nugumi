import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 18 D4: "a word of the day I choose myself", a form whose
/// text control writes state.word, a text view and a badge that show it,
/// was refused with "$.operations: Expected 1...128 operations", and the
/// agent invented a python operation that trimmed the word to have one. An
/// app whose views show its state and whose form writes it is state alone:
/// it declares no operation. Round 21 N1: it then staged but could never be
/// activated, since activation wanted a passing preview and gizmos_run had
/// nothing to run. Its preview is a render of its views from its state, and
/// that render is the passing preview.
@MainActor
final class GizmoStateOnlyAppTests: XCTestCase {
    private func wordOfTheDay(experience: GizmoExperienceV2 = .app, views: [GizmoViewV2]? = nil) -> GizmoManifestV2 {
        let word = GizmoViewBindingV2(source: .state, path: ["word"])
        return .init(id: "user.word-of-the-day", revision: "1", name: "Word of the day", origin: .user, experience: experience,
                     operations: [],
                     views: views ?? [
                        .init(id: "set", component: "form", controls: [.init(id: "word", kind: .text, label: "Word", binding: word)], config: ["label": .string("Set word")]),
                        .init(id: "show", component: "text", bindings: ["content": word]),
                     ],
                     state: .init(defaultValue: .object(["word": .string("")])),
                     badge: word)
    }

    private func host(in directory: URL) -> GizmoHostTools {
        let platform = GizmoPlatform(root: directory)
        return GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
    }

    func testAnAppOfStateAloneStagesAndItsFormSaves() throws {
        let manifest = wordOfTheDay()
        XCTAssertNoThrow(try manifest.validate())
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest))
        XCTAssertTrue(GizmoSurfaceModel.formNeedsSaveButton(manifest.views[0]), "a form of state-bound controls with no action gets a Save button")
        // A manifest that leaves operations out decodes as one with none.
        var json = try XCTUnwrap(try GizmoValueV2(encoding: manifest).objectValue)
        json["operations"] = nil
        let decoded = try GizmoValueV2.object(json).decode(GizmoManifestV2.self)
        XCTAssertEqual(decoded.operations, [])
        XCTAssertNoThrow(try decoded.validate())
    }

    /// Stage, preview, activate and place, end to end: the preview renders
    /// the views from the draft's state and returns no run, and activation
    /// takes that render as the passing preview.
    func testAStateOnlyAppIsPreviewedAsARenderActivatedAndPlaced() async throws {
        let manifest = wordOfTheDay()
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("state-only-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = host(in: directory)
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object([:])]), sessionID: "mcp")
        let draftID = try XCTUnwrap(staged["draftID"])
        XCTAssertEqual(staged["next"]?.stringValue, GizmoRenderCheck.stagedNext)
        XCTAssertTrue(try XCTUnwrap(staged["next"]?.stringValue).contains("renders its views from the draft's state, returns what they show and no run, and passes"))

        // Before any preview, activation still wants one.
        do {
            _ = try await host.handle("gizmos.activate", params: .object(["draftID": draftID, "fingerprint": try XCTUnwrap(staged["fingerprint"])]), sessionID: "mcp")
            XCTFail("no preview yet")
        } catch { XCTAssertTrue(error.localizedDescription.hasPrefix("Run a successful preview before activating"), error.localizedDescription) }

        // An agent's state_update on the draft, then the render shows it.
        _ = try await host.handle("state.update", params: .object(["gizmoID": .string(manifest.id), "draftID": draftID, "expectedRevision": .number(0), "value": .object(["word": .string("serendipity")])]), sessionID: "mcp")
        let preview = try await host.handle("gizmos.run", params: .object(["gizmoID": .string(manifest.id), "draftID": draftID]), sessionID: "mcp")
        XCTAssertNil(preview["run"], "nothing ran")
        XCTAssertNil(preview["artifacts"])
        XCTAssertEqual(preview["state"]?["revision"], .number(1))
        XCTAssertEqual(preview["state"]?["value"], .object(["word": .string("serendipity")]))
        XCTAssertEqual(preview["rendered"], .object([
            "views": .array([
                .object(["id": .string("set"), "component": .string("form"), "controls": .object(["word": .string("serendipity")])]),
                .object(["id": .string("show"), "component": .string("text"), "shows": .object(["content": .string("serendipity")])]),
            ]),
            "badge": .string("serendipity"),
        ]))
        XCTAssertEqual(preview["preview"]?.stringValue, GizmoRenderCheck.previewNote(draft: true))
        let draft = try XCTUnwrap(host.platform.packages.drafts.first { $0.id == draftID.stringValue })
        XCTAssertTrue(draft.previewSucceeded)
        XCTAssertEqual(draft.previewRunID, "render")

        let activated = try await host.handle("gizmos.activate", params: .object(["draftID": draftID, "fingerprint": try XCTUnwrap(staged["fingerprint"])]), sessionID: "mcp")
        XCTAssertEqual(activated["items"]?.arrayValue?.first?["activeRevision"], .string("1"))
        let placed = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(0), "operations": .array([
            .object(["op": .string("setEdge"), "edge": .string("right"), "gizmoIDs": .array([.string(manifest.id)])]),
        ])]), sessionID: "mcp")
        XCTAssertEqual(placed["revision"], .number(1))
        XCTAssertEqual(placed["edges"]?["right"], .array([.string(manifest.id)]))

        // Installed, a run is the same render of the installed instance's state.
        let installed = try await host.handle("gizmos.run", params: .object(["gizmoID": .string(manifest.id)]), sessionID: "mcp")
        XCTAssertNil(installed["run"])
        XCTAssertEqual(installed["state"]?["value"], .object(["word": .string("")]))
        XCTAssertEqual(installed["rendered"]?["badge"], .string(""))
        XCTAssertEqual(installed["preview"]?.stringValue, GizmoRenderCheck.previewNote(draft: false))
    }

    /// The render check refuses at staging what the views could not draw:
    /// a state key the default shape lacks, no state at all, or a binding
    /// to an operation the app does not have.
    func testAStateOnlyAppWhoseViewsCouldNotDrawIsRefusedAtStaging() {
        var wrongKey = wordOfTheDay()
        wrongKey.state = .init(defaultValue: .object(["term": .string("")]))
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(wrongKey)) { error in
            XCTAssertEqual(error.localizedDescription, "control \"word\" of view \"set\" writes state key word, which state.defaultValue does not declare (it holds term): an app with no operation shows and writes its state alone, so nothing else could put that key there. Add word to defaultValue, or bind a key it holds, then call gizmos_stage again.")
        }
        var noState = wordOfTheDay()
        noState.state = nil
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(noState)) { error in
            XCTAssertEqual(error.localizedDescription, "control \"word\" of view \"set\" writes state key word, and the app declares no state: an app with no operation is state alone, so declare state with a defaultValue object holding word, then call gizmos_stage again.")
        }
        let output = GizmoViewBindingV2(source: .output, operation: "make", name: "word", path: [])
        let bound = wordOfTheDay(views: [.init(id: "show", component: "text", bindings: ["content": output])])
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(bound)) { error in
            XCTAssertEqual(error.localizedDescription, "view \"show\" (text) binds content output of operation \"make\", and the app declares no operation, so no run could ever fill it. Bind it to a state key ({\"source\": \"state\", \"path\": [\"word\"]}) that defaultValue holds, or declare the operation, then call gizmos_stage again.")
        }
        // A schema decides the shape when there is one; a nested key the
        // default holds is found; an app with an operation is not checked here.
        var schema = wrongKey
        schema.state?.schema = .object(["type": .string("object")])
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(schema))
        var nested = wordOfTheDay()
        nested.state = .init(defaultValue: .object(["today": .object(["word": .string("")])]))
        nested.badge = .init(source: .state, path: ["today", "word"])
        nested.views = [.init(id: "show", component: "text", bindings: ["content": .init(source: .state, path: ["today", "word"])])]
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(nested))
        var tool = wrongKey
        tool.operations = [.init(id: "run", execution: .init(runtime: .prompt, instruction: "x"))]
        XCTAssertNoThrow(try GizmoRenderCheck.validate(tool))
    }

    func testAToolStillNeedsAnOperationAndAnAppStillNeedsAView() {
        XCTAssertThrowsError(try wordOfTheDay(experience: .tool).validate()) { error in
            XCTAssertEqual(error.localizedDescription, "$.operations: A tool needs at least one operation, the one the Ring and a shortcut run; only an app (experience app) may declare none, its views bound to state and its form writing it")
        }
        XCTAssertThrowsError(try wordOfTheDay(views: []).validate()) { error in
            XCTAssertEqual(error.localizedDescription, "$.views: An app requires at least one view")
        }
        var many = wordOfTheDay()
        many.operations = (0...GizmoProtocolLimitsV2.maxOperations).map { .init(id: "op\($0)", execution: .init(runtime: .prompt, instruction: "x")) }
        XCTAssertThrowsError(try many.validate()) { error in
            XCTAssertEqual(error.localizedDescription, "$.operations: Expected at most \(GizmoProtocolLimitsV2.maxOperations) operations")
        }
    }

    func testTheGuideAndTheSchemaSayAnAppMayDeclareNoOperation() {
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("An app may declare no operation at all: one whose views show its state and whose form writes it (a word of the day typed into a text control bound to state.word, shown by a text view and a badge bound to the same key) is state alone, staged with operations [], changed by the person's Save or an agent's state_update, and gizmos_run renders it instead of running anything: its reply is what the views and the badge show from the state, with no run, and for a draft that render is the passing preview gizmos_activate needs; a tool needs at least one operation, the first being what the Ring and a shortcut run."), GizmoComponentCatalog.authoringGuide)
        XCTAssertTrue(MCPToolCatalog.tools.first { $0.method == "gizmos.run" }?.description.contains("An app that declares no operation is rendered instead of run") ?? false)
        XCTAssertTrue(MCPInstructions.text.contains("An app that declares no operation is rendered instead"), MCPInstructions.text)
        XCTAssertTrue(GizmoWireSchemaV2.json.contains("An app whose views show its state and whose form writes it may declare none"), GizmoWireSchemaV2.json)
    }
}
