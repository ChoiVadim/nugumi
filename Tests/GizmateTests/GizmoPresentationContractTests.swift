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

    /// tester1 F2/F11 (2026-09-16): a native operation with the wrong ports
    /// staged fine and failed at run time with "This action expects text or
    /// source and text outputs." The catalog's contract is what staging
    /// checks, and the diagnostic names the port.
    func testNativeOperationsAreHeldToTheCapabilityContractWhenStaged() throws {
        func manifest(_ capability: String, inputs: [GizmoPortV2], outputs: [GizmoPortV2]) -> GizmoManifestV2 {
            .init(id: "user.native", revision: "1", name: "Native", origin: .user, operations: [
                .init(id: "run", inputs: inputs, outputs: outputs, execution: .init(runtime: .native, capability: capability), capabilities: [capability]),
            ])
        }
        func message(_ manifest: GizmoManifestV2) -> String? {
            do { try GizmoComponentCatalog.validate(manifest); return nil } catch { return error.localizedDescription }
        }
        XCTAssertNil(message(manifest("delivery.speak", inputs: [.init(name: "text", type: .text)], outputs: [])))
        XCTAssertNil(message(manifest("delivery.speak", inputs: [.init(name: "text", type: .markdown)], outputs: [.init(name: "text", type: .text)])))
        XCTAssertEqual(message(manifest("delivery.speak", inputs: [.init(name: "banana", type: .number)], outputs: [])),
                       "operation \"run\": delivery.speak reads inputs text; \"banana\" is not one of them; delivery.speak needs input \"text\" (text or markdown)")
        XCTAssertEqual(message(manifest("delivery.speak", inputs: [.init(name: "text", type: .number)], outputs: [])),
                       "operation \"run\": input \"text\" of delivery.speak is text or markdown, not number")
        XCTAssertEqual(message(manifest("delivery.speak", inputs: [.init(name: "text", type: .text, multiple: true)], outputs: [])),
                       "operation \"run\": input \"text\" of delivery.speak takes one value, not multiple")
        XCTAssertEqual(message(manifest("delivery.speak", inputs: [], outputs: [])),
                       "operation \"run\": delivery.speak needs input \"text\" (text or markdown)")
        XCTAssertEqual(message(manifest("delivery.speak", inputs: [.init(name: "text", type: .text)], outputs: [.init(name: "whatever", type: .image)])),
                       "operation \"run\": delivery.speak writes outputs text; \"whatever\" is not one of them")
        // The clipboard takes a picture too (2026-09-17, a clipboard history's copy again); a file is not one.
        XCTAssertNil(message(manifest("delivery.clipboard", inputs: [.init(name: "text", type: .image)], outputs: [.init(name: "text", type: .image)])))
        XCTAssertEqual(message(manifest("delivery.clipboard", inputs: [.init(name: "text", type: .text)], outputs: [.init(name: "text", type: .file)])),
                       "operation \"run\": output \"text\" of delivery.clipboard is text, markdown or image, not file")
        XCTAssertNil(message(manifest("capture.extract", inputs: [.init(name: "image", type: .image, acquisition: ["screenshot"])],
                                      outputs: [.init(name: "text", type: .text), .init(name: "annotations", type: .annotations)])))
        XCTAssertEqual(message(manifest("capture.extract", inputs: [.init(name: "image", type: .image)], outputs: [.init(name: "boxes", type: .annotations)])),
                       "operation \"run\": capture.extract writes outputs image, text, annotations; \"boxes\" is not one of them")
        // tester1 round 10 N3: the operation, the name and what exists, not
        // "This version of Gizmate does not provide calendar.addEvent."
        let capabilities = GizmoComponentCatalog.nativeCapabilities.keys.sorted().joined(separator: ", ")
        XCTAssertTrue(capabilities.contains("delivery.clipboard"), "the fixture lists the catalog")
        XCTAssertEqual(message(manifest("delivery.teleport", inputs: [], outputs: [])),
                       "operation \"run\" runs native capability \"delivery.teleport\", which does not exist. The native capabilities are \(capabilities); capabilities_list says what each takes and returns. Call gizmos_stage again.")
        // clipboard is an acquisition since round 10 request 7; telepathy never will be.
        var telepathy = manifest("delivery.speak", inputs: [.init(name: "url", type: .text, acquisition: ["telepathy"])], outputs: [])
        telepathy.operations[0].execution = .init(runtime: .prompt, instruction: "Clean the URL.")
        telepathy.operations[0].capabilities = []
        XCTAssertEqual(message(telepathy),
                       "input \"url\" of operation \"run\" asks for acquisition \"telepathy\", which does not exist. The acquisitions are selection, clipboard, ask, dictation, finderSelection, files, screenshot, screenshotText, screen, drawnScreen, drawnScreenshot, frontWindow, locale, power; capabilities_list describes each. Call gizmos_stage again.")
        XCTAssertNil(message(manifest("legacy.execute", inputs: [.init(name: "source", type: .text)], outputs: [.init(name: "result", type: .text)])),
                     "the compatibility executor has no contract to hold to")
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
