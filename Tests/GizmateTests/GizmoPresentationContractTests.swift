import XCTest
@testable import Gizmate
import GizmateToolAgentCore

@MainActor
final class GizmoPresentationContractTests: XCTestCase {
    func testUnsupportedEventsAndReadOnlyControlsFailAuthoringValidation() throws {
        let operation = GizmoOperationV2(id: "run", inputs: [.init(name: "source", type: .text)], outputs: [.init(name: "result", type: .text)], execution: .init(runtime: .prompt, instruction: "Repeat source"))
        var manifest = GizmoManifestV2(id: "user.form", revision: "1", name: "Form", origin: .user, operations: [operation], views: [
            .init(id: "form", component: "form", actions: [.init(id: "run", event: "click", operation: "run")])
        ])
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest))
        manifest.views[0].actions[0].event = "submit"
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest))
        manifest.views[0].controls = [.init(id: "text", kind: .text, binding: .init(source: .output, operation: "run", name: "result"))]
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest))
        manifest.views[0].controls[0].binding = .init(source: .input, operation: "run", name: "source")
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest))
        manifest.state = .init(defaultValue: .object(["file": .null]))
        manifest.views[0].controls = [.init(id: "file", kind: .file, binding: .init(source: .state, path: ["file"]))]
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest))
        manifest.operations[0].inputs.append(.init(name: "file", type: .file))
        manifest.views[0].controls[0].binding = .init(source: .input, operation: "run", name: "file")
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest))
    }

    func testSameRevisionDraftNeverClaimsDifferentBytesAreSaved() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let packages = GizmoPackageStore(root: root)
        var manifest = GizmoManifestV2(id: "user.exact-draft", revision: "1", name: "Draft", origin: .user, operations: [
            .init(id: "run", outputs: [.init(name: "result", type: .text)], execution: .init(runtime: .prompt, instruction: "First instruction"))
        ])
        func card(_ stage: GizmoStagedPackage) throws -> AgentCoreDraft {
            .init(id: stage.id, value: .object(["manifest": try .init(encoding: stage.manifest), "fingerprint": .string(stage.fingerprint)]))
        }
        let original = try packages.stage(manifest, files: [:])
        let savedCard = try card(original)
        _ = try packages.save(original.id)
        XCTAssertTrue(GizmoDraftPresentation.isInstalled(savedCard, in: packages))
        manifest.operations[0].execution.instruction = "Changed but same revision"
        let changed = try packages.stage(manifest, files: [:])
        let changedCard = try card(changed)
        XCTAssertFalse(GizmoDraftPresentation.isInstalled(changedCard, in: packages))
        XCTAssertThrowsError(try packages.save(changed.id))
        packages.discardDraft(changed.id)
        XCTAssertFalse(GizmoDraftPresentation.isInstalled(changedCard, in: packages))
        XCTAssertTrue(GizmoDraftPresentation.isInstalled(savedCard, in: packages))
    }

    func testSelectedTableCellsAndCollectionItemsKeepTheirOwnTypes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GizmoArtifactStore(directory: root)
        let producer = GizmoArtifactProducerV2(runID: "run", gizmoID: "test", gizmoRevision: "1", outputName: "result")
        let table = GizmoTableValueV2(columns: [.init(name: "score", type: .number)], rows: [.init(id: "stable", values: ["score": .number(7)])])
        let artifact = try store.publish(type: .table, value: .init(encoding: table), producer: producer)
        let row = GizmoArtifactReferenceV2(id: artifact.id, path: ["rows", "stable", "values"])
        let cell = GizmoArtifactReferenceV2(id: artifact.id, path: row.path + ["score"])
        XCTAssertEqual(GizmoSelectionMetadata.resolve(row, store: store)?.type, .record)
        XCTAssertEqual(GizmoSelectionMetadata.resolve(cell, store: store)?.type, .number)
        XCTAssertEqual(GizmoSelectionMetadata.resolve(cell, store: store)?.multiple, false)
        let items = [GizmoCollectionItemV2(id: "stable-item", type: .markdown, value: .string("# A result"))]
        let collection = try store.publish(type: .collection, value: .init(encoding: items), producer: producer)
        let selected = GizmoArtifactReferenceV2(id: collection.id, path: ["stable-item", "value"])
        XCTAssertEqual(GizmoSelectionMetadata.resolve(selected, store: store)?.type, .markdown)
        XCTAssertEqual(try store.value(selected), .string("# A result"))
    }
}
