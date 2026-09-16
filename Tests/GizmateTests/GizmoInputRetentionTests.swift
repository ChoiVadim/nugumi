import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 F36: every inline input an agent sent became an artifact that every
/// agent on the session could list and read, clipboard text included. Decided
/// 2026-09-16: an artifact is an output. An input is kept as one only when its
/// port declares `retain`.
@MainActor
final class GizmoInputRetentionTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-retention-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory)
        host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        platform.promptExecutor = { context in .init(outputs: ["answer": .string("\(context.inputs["copied"]?.stringValue?.count ?? 0) characters")]) }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func manifest(retain: Bool) -> GizmoManifestV2 {
        .init(id: retain ? "stranger.keeps" : "stranger.forgets", revision: "1", name: "Echo", origin: .user,
              operations: [.init(id: "run", inputs: [.init(name: "copied", type: .text, retain: retain)],
                                 outputs: [.init(name: "answer", type: .text)],
                                 execution: .init(runtime: .prompt, instruction: "Echo"))])
    }

    private func preview(_ manifest: GizmoManifestV2) async throws -> GizmoValueV2 {
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object([:])]), sessionID: "mcp")
        return try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string(manifest.id), "draftID": try XCTUnwrap(staged["draftID"]),
            "inputs": .object(["copied": .object(["kind": .string("inline"), "value": .string("sk-live-clipboard-token")])]),
        ]), sessionID: "mcp")
    }

    func testARunWithAnInlineInputLeavesNoInputArtifact() async throws {
        let reply = try await preview(manifest(retain: false))
        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"))
        XCTAssertEqual(reply["run"]?["inputs"]?["copied"]?["kind"], .string("inline"))
        XCTAssertEqual(platform.artifacts.artifacts.map(\.producer.outputName), ["answer"], "the output, and nothing the run was given")
        let listed = try await host.handle("artifacts.list", params: .object([:]), sessionID: "mcp")
        XCTAssertEqual(listed["total"], .number(1))
        let json = String(decoding: try JSONEncoder().encode(listed), as: UTF8.self)
        XCTAssertFalse(json.contains("sk-live-clipboard-token"), "another agent listing artifacts never meets the input")
    }

    func testAGizmoThatDeclaresRetainKeepsItsInput() async throws {
        let reply = try await preview(manifest(retain: true))
        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"))
        let reference = try XCTUnwrap(reply["run"]?["inputs"]?["copied"]?["artifact"]).decode(GizmoArtifactReferenceV2.self)
        XCTAssertEqual(try platform.artifacts.value(reference), .string("sk-live-clipboard-token"))
        XCTAssertEqual(Set(platform.artifacts.artifacts.map(\.producer.outputName)), ["input.copied", "answer"])
    }

    func testRetainIsAnInputsWord() {
        var wrong = manifest(retain: false)
        wrong.operations[0].outputs[0].retain = true
        XCTAssertThrowsError(try wrong.validate()) { error in
            XCTAssertEqual(error.localizedDescription, "$.operations.run.outputs.answer.retain: retain belongs on an input port: every output is kept as an artifact already")
        }
    }
}

extension GizmoInputRetentionTests {
    func testTheGuideAndInitializeTextSayInputsAreNotArtifacts() {
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("Inputs are not kept: a run leaves an artifact for each output it produced"))
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("the run's record there holds only its size and sha256"))
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("An input port with retain true is also kept as an artifact"))
        XCTAssertTrue(MCPInstructions.text.contains("the inputs you pass a run are not kept, as artifacts or in the run's record on disk"))
    }
}
