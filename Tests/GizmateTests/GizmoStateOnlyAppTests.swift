import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 18 D4: "a word of the day I choose myself", a form whose
/// text control writes state.word, a text view and a badge that show it,
/// was refused with "$.operations: Expected 1...128 operations", and the
/// agent invented a python operation that trimmed the word to have one. An
/// app whose views show its state and whose form writes it is state alone:
/// it declares no operation, and gizmos_run says so.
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

    func testAnAppOfStateAloneStagesAndItsFormSaves() async throws {
        let manifest = wordOfTheDay()
        XCTAssertNoThrow(try manifest.validate())
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest))
        XCTAssertTrue(GizmoSurfaceModel.formNeedsSaveButton(manifest.views[0]), "a form of state-bound controls with no action gets a Save button")

        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("state-only-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object([:])]), sessionID: "mcp")
        let draftID = try XCTUnwrap(staged["draftID"])
        do {
            _ = try await host.handle("gizmos.run", params: .object(["gizmoID": .string(manifest.id), "draftID": draftID]), sessionID: "mcp")
            XCTFail("nothing to run")
        } catch {
            XCTAssertEqual(error.localizedDescription, "user.word-of-the-day declares no operation: it is an app whose views show its state, so there is nothing to run. Read its state with state_read and change it with state_update.")
        }
        // A manifest that leaves operations out decodes as one with none.
        var json = try XCTUnwrap(try GizmoValueV2(encoding: manifest).objectValue)
        json["operations"] = nil
        let decoded = try GizmoValueV2.object(json).decode(GizmoManifestV2.self)
        XCTAssertEqual(decoded.operations, [])
        XCTAssertNoThrow(try decoded.validate())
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
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("An app may declare no operation at all: one whose views show its state and whose form writes it (a word of the day typed into a text control bound to state.word, shown by a text view and a badge bound to the same key) is state alone, staged with operations [], changed by the person's Save or an agent's state_update, and gizmos_run has nothing to run there; a tool needs at least one operation, the first being what the Ring and a shortcut run."), GizmoComponentCatalog.authoringGuide)
        XCTAssertTrue(GizmoWireSchemaV2.json.contains("An app whose views show its state and whose form writes it may declare none"), GizmoWireSchemaV2.json)
    }
}
