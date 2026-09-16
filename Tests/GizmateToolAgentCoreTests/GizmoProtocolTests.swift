import XCTest
@testable import GizmateToolAgentCore

final class GizmoProtocolTests: XCTestCase {
    private let manifestJSON = #"{"schemaVersion":2,"id":"user.explain","revision":"r1","name":"Explain","origin":"user","operations":[{"id":"run","inputs":[{"name":"text","type":"text"}],"outputs":[{"name":"answer","type":"markdown"}],"execution":{"runtime":"prompt","instruction":"Explain the supplied text."}}],"views":[{"id":"result","component":"markdown","bindings":{"content":{"source":"output","operation":"run","name":"answer"}}}]}"#

    private func fixture() throws -> GizmoManifestV2 {
        try JSONDecoder().decode(GizmoManifestV2.self, from: Data(manifestJSON.utf8))
    }

    func testNestedValuesRemainTypedAcrossRoundTrip() throws {
        let json = #"{"score":2.5,"enabled":true,"nested":[null,{"count":7,"ok":false}],"label":"7"}"#
        let value = try JSONDecoder().decode(GizmoValueV2.self, from: Data(json.utf8))
        XCTAssertEqual(value, .object([
            "score": .number(2.5), "enabled": .bool(true),
            "nested": .array([.null, .object(["count": .number(7), "ok": .bool(false)])]), "label": .string("7")
        ]))
        XCTAssertEqual(try JSONDecoder().decode(GizmoValueV2.self, from: JSONEncoder().encode(value)), value)
    }

    func testManifestDefaultsAndReferencesRoundTrip() throws {
        let manifest = try fixture()
        try manifest.validate()
        XCTAssertEqual(manifest.experience, .tool)
        XCTAssertEqual(manifest.operation(id: "run")?.input(named: "text")?.required, true)
        XCTAssertEqual(try JSONDecoder().decode(GizmoManifestV2.self, from: JSONEncoder().encode(manifest)), manifest)
    }

    func testRejectsUnknownVersionAndUnknownFields() throws {
        var manifest = try fixture()
        manifest.schemaVersion = 3
        XCTAssertThrowsError(try manifest.validate())
        let unknown = manifestJSON.replacingOccurrences(of: "\"runtime\":\"prompt\"", with: "\"runtime\":\"prompt\",\"command\":\"sh\"")
        XCTAssertThrowsError(try JSONDecoder().decode(GizmoManifestV2.self, from: Data(unknown.utf8)))
    }

    func testRejectsUnsafeEntryAndMissingOrConflictingRuntimeFields() throws {
        for entry in ["../main.py", "/main.py", "scripts/../../main.py", "scripts\\main.py", "scripts//main.py", "scripts/%2e%2e/main.py"] {
            var manifest = try fixture()
            manifest.operations[0].execution = .init(runtime: .python, entry: entry)
            XCTAssertThrowsError(try manifest.validate(), entry)
        }
        for execution in [GizmoExecutionV2(runtime: .python), .init(runtime: .prompt), .init(runtime: .native), .init(runtime: .prompt, instruction: "Explain", capability: "capture")] {
            var manifest = try fixture()
            manifest.operations[0].execution = execution
            XCTAssertThrowsError(try manifest.validate())
        }
        var valid = try fixture()
        valid.operations[0].execution = .init(runtime: .python, entry: "scripts/main.py")
        try valid.validate()
    }

    func testRejectsUndefinedOutputActionAndStateBindings() throws {
        var manifest = try fixture()
        manifest.views[0].bindings["content"]?.name = "missing"
        XCTAssertThrowsError(try manifest.validate())
        manifest = try fixture()
        manifest.views[0].actions = [.init(id: "submit", event: "click", operation: "missing")]
        XCTAssertThrowsError(try manifest.validate())
        manifest = try fixture()
        manifest.views[0].bindings["content"] = .init(source: .state, path: ["items"])
        XCTAssertThrowsError(try manifest.validate())
    }

    func testValidatesTypedRecordDefaultsAndRejectsWrongNestedTypes() throws {
        let schema: GizmoValueV2 = .object([
            "type": .string("object"), "properties": .object([
                "count": .object(["type": .string("number")]),
                "flags": .object(["type": .string("array"), "items": .object(["type": .string("boolean")])])
            ]), "required": .array([.string("count")]), "additionalProperties": .bool(false)
        ])
        let port = GizmoPortV2(name: "settings", type: .record, schema: schema)
        try GizmoValueV2.object(["count": .number(3), "flags": .array([.bool(true)])]).validate(for: port)
        XCTAssertThrowsError(try GizmoValueV2.object(["count": .string("3")]).validate(for: port))
        XCTAssertThrowsError(try GizmoValueV2.object(["count": .number(3), "surprise": .bool(true)]).validate(for: port))
        XCTAssertThrowsError(try GizmoValueV2.array([]).validate(for: port))
        var manifest = try fixture()
        manifest.operations[0].inputs[0].defaultValue = .number(8)
        XCTAssertThrowsError(try manifest.validate())
    }

    func testFilePathsArePreservedAndImageDoesNotBecomeText() throws {
        let file = GizmoValueV2.object(["path": .string("/tmp/run-abc/a.png"), "mediaType": .string("image/png")])
        try file.validate(as: .image)
        XCTAssertEqual(try JSONDecoder().decode(GizmoValueV2.self, from: JSONEncoder().encode(file)), file)
        XCTAssertThrowsError(try GizmoValueV2.string("/tmp/a.png").validate(as: .image))
        XCTAssertThrowsError(try GizmoValueV2.object(["path": .string("")]).validate(as: .file))
    }

    func testTableAndCollectionPreserveStableItemIDsAndTypes() throws {
        let table: GizmoValueV2 = .object([
            "columns": .array([.object(["name": .string("size"), "type": .string("number")])]),
            "rows": .array([.object(["id": .string("row-1"), "values": .object(["size": .number(12)])])])
        ])
        try table.validate(as: .table)
        let collection: GizmoValueV2 = .array([.object(["id": .string("item-1"), "type": .string("table"), "value": table])])
        try collection.validate(as: .collection)
        XCTAssertThrowsError(try GizmoValueV2.array([.object(["id": .string("item-1"), "type": .string("number"), "value": .string("12")])]).validate(as: .collection))
        XCTAssertThrowsError(try GizmoValueV2.array([.object(["id": .string("same"), "type": .string("text"), "value": .string("a")]), .object(["id": .string("same"), "type": .string("text"), "value": .string("b")])]).validate(as: .collection))
    }

    func testInputBindingRequiresExactlyOneInlineValueOrArtifact() throws {
        try GizmoInputBindingV2.inline(.null).validate()
        let reference = GizmoArtifactReferenceV2(id: "a1", revision: "r1", path: ["rows", "0"])
        let binding = GizmoInputBindingV2.artifact(reference)
        try binding.validate()
        XCTAssertEqual(try JSONDecoder().decode(GizmoInputBindingV2.self, from: JSONEncoder().encode(binding)), binding)
        XCTAssertThrowsError(try GizmoInputBindingV2(kind: .inline, artifact: reference).validate())
        XCTAssertThrowsError(try GizmoInputBindingV2(kind: .artifact, value: .bool(true), artifact: reference).validate())
    }

    func testTypedInputBindingRejectsMismatchedInlineDataAndDefersArtifactResolution() throws {
        let port = GizmoPortV2(name: "count", type: .number)
        try GizmoInputBindingV2.inline(.number(12)).validate(for: port)
        XCTAssertThrowsError(try GizmoInputBindingV2.inline(.string("twelve")).validate(for: port))
        let multiple = GizmoPortV2(name: "counts", type: .number, multiple: true, schema: .object(["minimum": .number(0)]))
        try GizmoInputBindingV2.inline(.array([.number(0), .number(12)])).validate(for: multiple)
        XCTAssertThrowsError(try GizmoInputBindingV2.inline(.number(12)).validate(for: multiple))
        XCTAssertThrowsError(try GizmoInputBindingV2.inline(.array([.number(-1)])).validate(for: multiple))
        try GizmoInputBindingV2.artifact(.init(id: "artifact-1", revision: "r1")).validate(for: port)
    }

    func testAcquisitionProvidersPreserveFallbackOrderAndRejectDuplicates() throws {
        let data = Data(#"{"name":"text","type":"text","acquisition":["selection","ask"]}"#.utf8)
        var port = try JSONDecoder().decode(GizmoPortV2.self, from: data)
        try port.validate()
        XCTAssertEqual(port.acquisition, ["selection", "ask"])
        XCTAssertEqual(try JSONDecoder().decode(GizmoPortV2.self, from: JSONEncoder().encode(port)).acquisition, ["selection", "ask"])
        XCTAssertEqual(GizmoPortV2(name: "text", type: .text).acquisition, [])
        port.acquisition = ["selection", "selection"]
        XCTAssertThrowsError(try port.validate())
        port.acquisition = ["selection", " "]
        XCTAssertThrowsError(try port.validate())
    }

    func testRejectsNonfiniteOversizedAndDeepValues() throws {
        XCTAssertThrowsError(try GizmoValueV2.number(.infinity).validate(as: .number))
        XCTAssertThrowsError(try GizmoValueV2.string(String(repeating: "a", count: 1_048_577)).validate(as: .text))
        var deep: GizmoValueV2 = .null
        for _ in 0..<34 { deep = .array([deep]) }
        XCTAssertThrowsError(try deep.validate())
    }

    func testAppStateActionsControlsAndLifecycleUseOneContract() throws {
        let state = GizmoStateDefinitionV2(defaultValue: .object(["items": .array([]), "query": .string("")]))
        let operation = GizmoOperationV2(id: "summarize", inputs: [.init(name: "text", type: .text)], outputs: [.init(name: "summary", type: .markdown)], execution: .init(runtime: .prompt, instruction: "Summarize"))
        let view = GizmoViewV2(id: "inbox", component: "list", bindings: ["items": .init(source: .state, path: ["items"])], actions: [
            .init(id: "summarize", event: "click", operation: "summarize", inputs: ["text": .init(source: .item, path: ["text"])], stateTarget: ["items"])
        ], controls: [.init(id: "search", kind: .text, binding: .init(source: .state, path: ["query"]))])
        var app = GizmoManifestV2(id: "user.inbox", revision: "r1", name: "Inbox", origin: .user, experience: .app, operations: [operation], views: [view], lifecycle: .init(onRefresh: "summarize", refreshIntervalSeconds: 60), state: state)
        try app.validate()
        XCTAssertEqual(try JSONDecoder().decode(GizmoManifestV2.self, from: JSONEncoder().encode(app)), app)
        app.views[0].controls[0].binding?.path = ["missing"]
        XCTAssertThrowsError(try app.validate())
        app.views = []
        XCTAssertThrowsError(try app.validate())
    }

    func testNativeCapabilitiesMustBeDeclaredAndLifecycleTargetsMustExist() throws {
        var manifest = try fixture()
        manifest.operations[0].execution = .init(runtime: .native, capability: "capture")
        XCTAssertThrowsError(try manifest.validate())
        manifest.operations[0].capabilities = ["capture"]
        try manifest.validate()
        manifest.lifecycle = .init(onMount: "missing")
        XCTAssertThrowsError(try manifest.validate())
        // The clipboard trigger names an operation like the other three.
        manifest.lifecycle = .init(onClipboardChange: "missing")
        XCTAssertThrowsError(try manifest.validate())
        manifest.lifecycle = .init(onClipboardChange: manifest.operations[0].id)
        try manifest.validate()
    }

    func testArtifactAndRunRoundTripRetainTypedNamedOutputs() throws {
        let artifact = GizmoArtifactV2(id: "artifact-1", type: .number, value: .number(12), producer: .init(runID: "run-1", gizmoID: "user.count", gizmoRevision: "r1", outputName: "count"))
        try artifact.validate()
        XCTAssertEqual(try JSONDecoder().decode(GizmoArtifactV2.self, from: JSONEncoder().encode(artifact)), artifact)
        let run = GizmoRunV2(id: "run-1", gizmoID: "user.count", gizmoRevision: "r1", operationID: "count", status: .succeeded, inputs: ["text": .inline(.string("hello"))], outputs: ["count": .init(id: artifact.id, revision: artifact.revision)])
        try run.validate()
        XCTAssertEqual(try JSONDecoder().decode(GizmoRunV2.self, from: JSONEncoder().encode(run)), run)
        var invalid = artifact
        invalid.value = .string("12")
        XCTAssertThrowsError(try invalid.validate())
    }

    func testPrimitivePortBindingCannotReadANonexistentField() throws {
        var manifest = try fixture()
        manifest.views[0].bindings["content"]?.path = ["missing"]
        XCTAssertThrowsError(try manifest.validate())
    }
}
