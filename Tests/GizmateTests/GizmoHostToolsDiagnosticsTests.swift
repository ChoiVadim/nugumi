import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// Every MCP error must be something an agent can act on from the message
/// alone: the field, the expected value, and the next call. Each test here
/// pins one message from the QA reports of 2026-09-16.
@MainActor
final class GizmoHostToolsDiagnosticsTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-diagnostics-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory)
        host = GizmoHostTools(platform: platform, library: GizmoLibraryService(
            packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func message(_ method: String, _ params: GizmoValueV2) async -> String {
        do {
            _ = try await host.handle(method, params: params, sessionID: "mcp")
            return "no error"
        } catch { return MCPSession.errorText(error) }
    }

    private func manifest(id: String = "user.diag", state: GizmoStateDefinitionV2? = nil) -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: "Diag", origin: .user,
              operations: [.init(id: "run", inputs: [.init(name: "source", type: .text), .init(name: "extra", type: .text, required: false)],
                                 outputs: [.init(name: "result", type: .text)],
                                 execution: .init(runtime: .prompt, instruction: "Echo"))],
              state: state)
    }

    @discardableResult
    private func install(_ manifest: GizmoManifestV2) throws -> String {
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        return manifest.id
    }

    // tester2: "origin: No value associated with key CodingKeys(stringValue: "origin", intValue: nil)"
    func testMissingManifestFieldNamesThePathTheExpectedValueAndTheNextCall() async throws {
        let missingOrigin: GizmoValueV2 = .object(["manifest": .object([
            "schemaVersion": .number(2), "id": .string("user.x"), "revision": .string("1"), "name": .string("X"), "operations": .array([]),
        ]), "files": .object([:])])
        let missingOriginText = await message("gizmos.stage", missingOrigin)
        XCTAssertEqual(missingOriginText, "$.origin: Required field is missing; expected one of bundled, user. Fix the manifest and call gizmos_stage again; the schema is in capabilities_list.")

        let wrongType: GizmoValueV2 = .object(["manifest": .object([
            "schemaVersion": .number(2), "id": .string("user.x"), "revision": .string("1"), "name": .string("X"), "origin": .string("user"),
            "operations": .array([.object(["id": .string("run"), "execution": .string("prompt")])]),
        ]), "files": .object([:])])
        let wrongTypeText = await message("gizmos.stage", wrongType)
        XCTAssertEqual(wrongTypeText, "$.operations[0].execution: Expected an object but found a string. Fix the manifest and call gizmos_stage again; the schema is in capabilities_list.")

        let unknownField: GizmoValueV2 = .object(["manifest": .object([
            "schemaVersion": .number(2), "id": .string("user.x"), "revision": .string("1"), "name": .string("X"), "origin": .string("user"),
            "operations": .array([]), "colour": .string("red"),
        ]), "files": .object([:])])
        let unknownFieldText = await message("gizmos.stage", unknownField)
        XCTAssertEqual(unknownFieldText, "$.colour: Unknown V2 field: colour. Fix the manifest and call gizmos_stage again; the schema is in capabilities_list.")
    }
}
