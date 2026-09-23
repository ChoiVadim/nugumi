import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// What a stranger's agent reads and relies on: the wire shapes, the guide
/// text and the contracts tester1 had to guess at (round 1 F3–F10, round 2
/// N-series). Each test is that read.
@MainActor
final class GizmoGuideContractTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-guide-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory)
        host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func message(_ method: String, _ params: GizmoValueV2) async -> String {
        do { _ = try await host.handle(method, params: params, sessionID: "mcp"); return "no error" } catch { return MCPSession.errorText(error) }
    }

    @discardableResult
    private func install(_ id: String, experience: GizmoExperienceV2 = .tool) throws -> GizmoManifestV2 {
        let manifest = GizmoManifestV2(id: id, revision: "1", name: id, origin: .user, experience: experience,
            operations: [.init(id: "run", inputs: [.init(name: "source", type: .text)], outputs: [.init(name: "result", type: .text)],
                               execution: .init(runtime: .prompt, instruction: "Echo"))],
            views: experience == .app ? [.init(id: "v", component: "text")] : [])
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        return manifest
    }

    // F8 / N2: inspect returned {"gizmo":{"_0":…}} while apply took {kind, id}, so a folder
    // could not be round-tripped and upsertFolder refused the documented shape.
    func testRingItemsReadAndWriteAsKindAndID() async throws {
        try install("user.a")
        let folder: GizmoValueV2 = .object(["id": .string("f1"), "name": .string("Folder"), "icon": .string("folder"),
            "slots": .array([.object(["kind": .string("gizmo"), "id": .string("user.a")]), .object(["kind": .string("empty")])])])
        let applied = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(0), "operations": .array([
            .object(["op": .string("upsertFolder"), "folder": folder]),
            .object(["op": .string("setRingSlot"), "path": .array([]), "index": .number(0), "item": .object(["kind": .string("folder"), "id": .string("f1")])]),
        ])]), sessionID: "mcp")
        XCTAssertEqual(applied["ring"]?["slots"]?.arrayValue?.first, .object(["kind": .string("folder"), "id": .string("f1")]))
        XCTAssertEqual(applied["ring"]?["folders"]?.arrayValue?.first?["slots"], folder["slots"], "what was written reads back in the same shape")

        // Round trip: the inspected folder goes straight back into upsertFolder.
        let inspected = try await host.handle("workspace.inspect", params: .object([:]), sessionID: "mcp")
        let readBack = try XCTUnwrap(inspected["ring"]?["folders"]?.arrayValue?.first)
        let again = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(1), "operations": .array([
            .object(["op": .string("upsertFolder"), "folder": readBack]),
        ])]), sessionID: "mcp")
        XCTAssertEqual(again["revision"], .number(2))

        // Files written before this change still load.
        let legacy = #"{"schemaVersion":1,"revision":3,"ring":{"slots":[{"gizmo":{"_0":"user.a"}},{"empty":{}},{"folder":{"_0":"f1"}}],"folders":[]},"edges":{"top":[],"left":[],"right":[],"dismissalByGizmo":{}},"shortcuts":{},"overrides":{},"disabledBundledGizmos":[]}"#
        let decoded = try JSONDecoder().decode(GizmoWorkspaceV1.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.ring.slots, [.gizmo("user.a"), .empty, .folder("f1")])
        let encoded = String(decoding: try JSONEncoder().encode(decoded.ring.slots[0]), as: UTF8.self)
        XCTAssertFalse(encoded.contains("_0"), encoded)
    }

    // N6: upsertFolder accepted gizmo ids that no longer exist while setRingSlot refused them.
    func testFolderEditsRefuseDanglingGizmoIDs() async throws {
        let folder: GizmoValueV2 = .object(["id": .string("f1"), "name": .string("Folder"), "icon": .string("folder"),
            "slots": .array([.object(["kind": .string("gizmo"), "id": .string("user.gone")])])])
        let refused = await message("workspace.apply", .object(["expectedRevision": .number(0), "operations": .array([.object(["op": .string("upsertFolder"), "folder": folder])])]))
        XCTAssertEqual(refused, "No gizmo user.gone exists. gizmos_list names the installed ones.")
    }

    // N12: taking a pinned gizmo off its edge failed with "Only an Edge gizmo can have a dismissal mode."
    func testRemovingAGizmoFromAnEdgeDropsItsDismissal() async throws {
        try install("user.app", experience: .app)
        try install("user.other", experience: .app)
        _ = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(0), "operations": .array([
            .object(["op": .string("setEdge"), "edge": .string("right"), "gizmoIDs": .array([.string("user.app"), .string("user.other")])]),
            .object(["op": .string("setDismissal"), "gizmoID": .string("user.app"), "dismissal": .string("pinned")]),
        ])]), sessionID: "mcp")
        let removed = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(1), "operations": .array([
            .object(["op": .string("setEdge"), "edge": .string("right"), "gizmoIDs": .array([.string("user.other")])]),
        ])]), sessionID: "mcp")
        XCTAssertEqual(removed["edges"]?["right"], .array([.string("user.other")]))
        XCTAssertEqual(removed["edges"]?["dismissalByGizmo"], .object([:]), "the dismissal left with the gizmo")
        let orphan = await message("workspace.apply", .object(["expectedRevision": .number(2), "operations": .array([
            .object(["op": .string("setDismissal"), "gizmoID": .string("user.app"), "dismissal": .string("autoHide")]),
        ])]))
        XCTAssertEqual(orphan, "user.app has a dismissal mode but is on no edge; place it with setEdge, or clear it with setDismissal null.")
    }

    // tester1 round 6 N7: setEdge top with a timer took Ask off the top edge and its
    // "pinned" with it, and the reply said nothing.
    func testTakingAGizmoOffTheEdgesSaysWhatWentWithItAndWhereItIs() async throws {
        try install("user.ask", experience: .app)
        try install("user.timer", experience: .app)
        try install("user.notes", experience: .app)
        _ = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(0), "operations": .array([
            .object(["op": .string("upsertFolder"), "folder": .object(["id": .string("r6-folder"), "name": .string("Round 6"), "icon": .string("folder"), "slots": .array([])])]),
            .object(["op": .string("setRingSlot"), "path": .array([]), "index": .number(0), "item": .object(["kind": .string("folder"), "id": .string("r6-folder")])]),
            .object(["op": .string("setRingSlot"), "path": .array([.string("r6-folder")]), "index": .number(2), "item": .object(["kind": .string("gizmo"), "id": .string("user.notes")])]),
            .object(["op": .string("setEdge"), "edge": .string("top"), "gizmoIDs": .array([.string("user.ask")])]),
            .object(["op": .string("setDismissal"), "gizmoID": .string("user.ask"), "dismissal": .string("pinned")]),
            .object(["op": .string("setEdge"), "edge": .string("left"), "gizmoIDs": .array([.string("user.notes")])]),
        ])]), sessionID: "mcp")

        let replaced = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(1), "operations": .array([
            .object(["op": .string("setEdge"), "edge": .string("top"), "gizmoIDs": .array([.string("user.timer")])]),
            .object(["op": .string("setEdge"), "edge": .string("left"), "gizmoIDs": .array([])]),
        ])]), sessionID: "mcp")
        XCTAssertEqual(replaced["edges"]?["top"], .array([.string("user.timer")]))
        XCTAssertEqual(replaced["displaced"], .array([
            .object(["gizmoID": .string("user.ask"), "edge": .string("top"), "reachable": .bool(false), "clearedDismissal": .string("pinned"),
                     "next": .string("user.ask left the top edge, and its dismissal \"pinned\" was cleared with it. It is on no ring slot and no edge now, so nobody can reach it; setEdge top with it and setDismissal pinned puts it back, or setRingSlot puts it on the ring.")]),
            .object(["gizmoID": .string("user.notes"), "edge": .string("left"), "reachable": .bool(true),
                     "next": .string("user.notes left the left edge. It is still on the ring at slot 2 of folder \"Round 6\" (id \"r6-folder\").")]),
        ]))

        // Moving between edges or reordering displaces nothing.
        let moved = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(2), "operations": .array([
            .object(["op": .string("setEdge"), "edge": .string("top"), "gizmoIDs": .array([])]),
            .object(["op": .string("setEdge"), "edge": .string("right"), "gizmoIDs": .array([.string("user.timer")])]),
        ])]), sessionID: "mcp")
        XCTAssertNil(moved["displaced"])
    }

    private func nativeManifest(_ id: String, outputs: [GizmoPortV2], config: [String: GizmoValueV2] = [:]) -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: id, origin: .user, operations: [
            .init(id: "run", inputs: [.init(name: "image", type: .image)], outputs: outputs,
                  execution: .init(runtime: .native, capability: "capture.extract", config: config), capabilities: ["capture.extract"]),
        ])
    }

    private func sampleImage() throws -> URL {
        let url = directory.appendingPathComponent("sample.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: url)
        return url
    }

    // N1: capture.extract with a subset of its outputs failed every run with "undeclared output".
    func testNativeOperationKeepsOnlyTheOutputsItDeclares() async throws {
        let manifest = nativeManifest("user.ocr", outputs: [.init(name: "text", type: .text)])
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        platform.authorize = { _, _ in true }
        platform.nativeExecutors["capture.extract"] = { context in
            .init(outputs: ["image": context.inputs["image"] ?? .null, "text": .string("Invoice 4471"), "annotations": .array([])])
        }
        let image = try sampleImage()
        let result = try await host.handle("gizmos.run", params: .object(["gizmoID": .string("user.ocr"), "inputs": .object([
            "image": .object(["kind": .string("inline"), "value": .object(["path": .string(image.path), "mediaType": .string("image/png")])]),
        ])]), sessionID: "mcp")
        let run = try XCTUnwrap(result["run"]).decode(GizmoRunV2.self)
        XCTAssertEqual(run.status, .succeeded)
        XCTAssertEqual(Set(run.outputs.keys), ["text"])
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["text"])), .string("Invoice 4471"))
    }

    // N7: an inline file path from an agent was refused as "The result file is outside this run's allowed files."
    func testAgentInlineFilePathsAreReadAndARingRunStillIsNot() async throws {
        let manifest = nativeManifest("user.ocr2", outputs: [.init(name: "text", type: .text)])
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        platform.authorize = { _, _ in true }
        platform.nativeExecutors["capture.extract"] = { _ in .init(outputs: ["text": .string("ok")]) }
        let missing = await message("gizmos.run", .object(["gizmoID": .string("user.ocr2"), "inputs": .object([
            "image": .object(["kind": .string("inline"), "value": .object(["path": .string(directory.appendingPathComponent("nope.png").path)])]),
        ])]))
        XCTAssertEqual(missing, "input \"image\": \"\(directory.appendingPathComponent("nope.png").path)\" is not a readable file. Pass an existing file's absolute path, or an artifact from artifacts_list.")
        let image = try sampleImage()
        let binding: [String: GizmoInputBindingV2] = ["image": .inline(.object(["path": .string(image.path)]))]
        do {
            _ = try await platform.run(gizmoID: "user.ocr2", inputs: binding, scope: .init(sessionID: "ring"))
            XCTFail("a ring run may not read an arbitrary path")
        } catch {
            XCTAssertEqual(error.localizedDescription, "input \"image\" names a file this run may not read. A path must come from the user's own pick (files, screenshot) or an artifact from artifacts_list.")
        }
    }

    // N8 and the F11 leftover: an unlisted config key staged cleanly, and only the first port problem was reported.
    func testNativeStagingReportsEveryPortAndConfigProblemAtOnce() async throws {
        var manifest = nativeManifest("user.probe", outputs: [.init(name: "whatever", type: .image)], config: ["language": .string("ko")])
        manifest.operations[0].inputs = [.init(name: "banana", type: .number)]
        let text = await message("gizmos.stage", .object(["manifest": try .init(encoding: manifest), "files": .object([:])]))
        XCTAssertEqual(text, "operation \"run\": capture.extract reads inputs image; \"banana\" is not one of them; capture.extract needs input \"image\" (image); capture.extract writes outputs image, text, annotations; \"whatever\" is not one of them; capture.extract takes no config keys; \"language\" is not one")
    }

    // N11: an image artifact could not feed a multiple file port.
    func testOneImageArtifactFeedsAMultipleFilePortAsAListOfOne() async throws {
        let manifest = GizmoManifestV2(id: "user.batch", revision: "1", name: "Batch", origin: .user, operations: [
            .init(id: "run", inputs: [.init(name: "files", type: .file, multiple: true)], outputs: [.init(name: "count", type: .number)],
                  execution: .init(runtime: .prompt, instruction: "Count")),
        ])
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        let image = try sampleImage()
        let producer = GizmoArtifactProducerV2(runID: "r", gizmoID: "user.batch", gizmoRevision: "1", outputName: "image")
        let artifact = try platform.artifacts.publish(type: .image, value: .object(["path": .string(image.path), "mediaType": .string("image/png")]), producer: producer, fileRoots: [directory])
        try host.attach([.init(id: artifact.id)], to: "mcp")
        platform.promptExecutor = { context in .init(outputs: ["count": .number(Double(context.inputs["files"]?.arrayValue?.count ?? -1))]) }
        let result = try await host.handle("gizmos.run", params: .object(["gizmoID": .string("user.batch"), "inputs": .object([
            "files": .object(["kind": .string("artifact"), "artifact": .object(["id": .string(artifact.id)])]),
        ])]), sessionID: "mcp")
        let run = try XCTUnwrap(result["run"]).decode(GizmoRunV2.self)
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["count"])), .number(1))
    }

    // tester1 round 6 N6: {path} into a multiple file port was refused three times with
    // "expects an array of file values … Call gizmos_run again with a file value."
    func testOneInlineValueFeedsAMultiplePortAsAListOfOne() async throws {
        let manifest = GizmoManifestV2(id: "user.rename", revision: "1", name: "Rename", origin: .user, operations: [
            .init(id: "rename", inputs: [.init(name: "files", type: .file, multiple: true, acquisition: ["finderSelection", "files"])],
                  outputs: [.init(name: "summary", type: .text)], execution: .init(runtime: .prompt, instruction: "Count")),
        ])
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        var received: [GizmoValueV2] = []
        platform.promptExecutor = { context in
            received = context.inputs["files"]?.arrayValue ?? []
            return .init(outputs: ["summary": .string("\(received.count)")])
        }
        let image = try sampleImage()
        let result = try await host.handle("gizmos.run", params: .object(["gizmoID": .string("user.rename"), "inputs": .object([
            "files": .object(["kind": .string("inline"), "value": .object(["path": .string(image.path)])]),
        ])]), sessionID: "mcp")
        XCTAssertEqual(result["run"]?["status"], .string("succeeded"))
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?["originalPath"], .string(image.path), "the one file is the person's, as it would be in a list")

        // A value that is wrong inside the list still says the list is what the port takes.
        let wrong = await message("gizmos.run", .object(["gizmoID": .string("user.rename"), "inputs": .object([
            "files": .object(["kind": .string("inline"), "value": .string(image.path)]),
        ])]))
        XCTAssertEqual(wrong, "input \"files\" of operation \"rename\" expects an array of file values; got a string \(GizmoValueV2.string(image.path).platformPreview). Call gizmos_run again with an array of file values.")
    }

    // F34: state_update accepted "not an object at all" over a {count: 0} default.
    func testStateUpdateIsHeldToTheDefaultStateShape() async throws {
        let manifest = GizmoManifestV2(id: "user.tally", revision: "1", name: "Tally", origin: .user, experience: .app,
            operations: [.init(id: "increment", execution: .init(runtime: .prompt, instruction: "x"))],
            views: [.init(id: "v", component: "text")], state: .init(defaultValue: .object(["count": .number(0), "meta": .object(["label": .string("")])])))
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        let string = await message("state.update", .object(["gizmoID": .string("user.tally"), "expectedRevision": .number(0), "value": .string("not an object at all")]))
        XCTAssertEqual(string, "$: Expected an object like the app's default state {\"count\":0,\"meta\":{\"label\":\"\"}} but found a string. Call state_update again with a value shaped like the app's default state.")
        let kind = await message("state.update", .object(["gizmoID": .string("user.tally"), "expectedRevision": .number(0), "value": .object(["count": .string("many")])]))
        XCTAssertEqual(kind, "$.count: Expected a number (the app's default state has count: 0) but found a string. Call state_update again with a value shaped like the app's default state.")
        let nested = await message("state.update", .object(["gizmoID": .string("user.tally"), "expectedRevision": .number(0), "value": .object(["meta": .object(["label": .number(1)])])]))
        XCTAssertEqual(nested, "$.meta.label: Expected a string (the app's default state has label: \"\") but found a number. Call state_update again with a value shaped like the app's default state.")
        let ok = try await host.handle("state.update", params: .object(["gizmoID": .string("user.tally"), "expectedRevision": .number(0), "value": .object(["count": .number(3), "extra": .string("fine")])]), sessionID: "mcp")
        XCTAssertEqual(ok["revision"], .number(1), "extra keys and matching kinds are fine")
    }

    // tester1 round 10 N2: a python operation's wrongly shaped state was
    // blamed on state_update, which had been right; the agent rewrote the
    // state and met the same failure.
    func testStateAnOperationReturnsIsRefusedInTheOperationsName() async throws {
        var manifest = GizmoManifestV2(id: "user.mover", revision: "1", name: "Mover", origin: .user, experience: .app,
            operations: [.init(id: "sweep", execution: .init(runtime: .prompt, instruction: "x"))],
            views: [.init(id: "v", component: "text")], state: .init(defaultValue: .object(["since": .string("")])))
        var draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        platform.promptExecutor = { _ in .init(outputs: [:], state: .object(["since": .number(1_758_000_000)])) }
        let shape = await message("gizmos.run", .object(["gizmoID": .string("user.mover"), "operationID": .string("sweep")]))
        XCTAssertEqual(shape, "Operation \"sweep\" returned state.since as a number where the app's state expects a string (the app's default state has since: \"\"). Return state in that shape from the operation, or declare state.schema for the shape it returns.")
        XCTAssertFalse(shape.contains("state_update"), shape)

        manifest.revision = "2"
        manifest.state = .init(schema: .object(["type": .string("object"), "properties": .object(["since": .object(["type": .string("string")])])]), defaultValue: .object(["since": .string("")]))
        draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        let schema = await message("gizmos.run", .object(["gizmoID": .string("user.mover"), "operationID": .string("sweep")]))
        XCTAssertEqual(schema, "Operation \"sweep\" returned state that does not match the app's state.schema: state.since: Value does not match schema type string. Return state that matches state.schema from the operation.")
    }

    // F35: artifacts_list inlined every value (920 KB, 900 KB of it one artifact), with no filter or paging.
    func testArtifactListIsAPageOfSummariesWithFilters() async throws {
        func publish(_ gizmoID: String, run: String, _ value: GizmoValueV2, type: GizmoDataTypeV2 = .text) throws -> GizmoArtifactV2 {
            try platform.artifacts.publish(type: type, value: value, producer: .init(runID: run, gizmoID: gizmoID, gizmoRevision: "1", outputName: "result"))
        }
        func ids(_ list: GizmoValueV2) -> [String] { list["artifacts"]?.arrayValue?.compactMap { $0["id"]?.stringValue } ?? [] }
        let bulk = try publish("user.bulk", run: "run-1", .string(String(repeating: "x", count: 900_000)))
        let hello = try publish("user.words", run: "run-2", .string("hello"))
        let count = try publish("user.words", run: "run-3", .number(3), type: .number)
        try host.attach([bulk, hello, count].map { .init(id: $0.id) }, to: "mcp")

        let all = try await host.handle("artifacts.list", params: .object([:]), sessionID: "mcp")
        XCTAssertEqual(ids(all), [count.id, hello.id, bulk.id], "newest first")
        XCTAssertEqual(all["total"], .number(3))
        XCTAssertNil(all["next"])
        let summary = try XCTUnwrap(all["artifacts"]?.arrayValue?.last)
        XCTAssertNil(summary["value"], "the value is artifacts_read's")
        XCTAssertEqual(summary["bytes"], .number(900_002))
        XCTAssertEqual(summary["type"], .string("text"))
        XCTAssertEqual(summary["producer"]?["runID"], .string("run-1"))
        XCTAssertEqual(summary["preview"]?.stringValue?.count, 81)
        XCTAssertLessThan(try GizmoDisk.encode(all).count, 4_000, "one big artifact no longer makes the list big")

        let first = try await host.handle("artifacts.list", params: .object(["gizmoID": .string("user.words"), "limit": .number(1)]), sessionID: "mcp")
        XCTAssertEqual(ids(first), [count.id])
        XCTAssertEqual(first["total"], .number(2))
        XCTAssertEqual(first["next"], .string("1 older. Call artifacts_list again with offset 1."))
        let second = try await host.handle("artifacts.list", params: .object(["gizmoID": .string("user.words"), "limit": .number(1), "offset": .number(1)]), sessionID: "mcp")
        XCTAssertEqual(ids(second), [hello.id])
        XCTAssertNil(second["next"])
        let byRun = try await host.handle("artifacts.list", params: .object(["runID": .string("run-2")]), sessionID: "mcp")
        XCTAssertEqual(ids(byRun), [hello.id])
        let byType = try await host.handle("artifacts.list", params: .object(["type": .string("number")]), sessionID: "mcp")
        XCTAssertEqual(ids(byType), [count.id])

        let badType = await message("artifacts.list", .object(["type": .string("txt")]))
        XCTAssertEqual(badType, "type \"txt\" is not a data type; use one of text, markdown, number, boolean, image, audio, video, file, record, table, collection, annotations.")
        let badLimit = await message("artifacts.list", .object(["limit": .number(500)]))
        XCTAssertEqual(badLimit, "limit must be an integer from 1 to 200; omit it for 50.")
    }

    // F31: timeoutSeconds 999999 staged without complaint, and neither the schema nor the guide gave its default or maximum.
    func testPythonTimeoutHasADocumentedDefaultAndAnEnforcedMaximum() async throws {
        func staged(_ timeout: GizmoValueV2?) async throws -> String {
            let manifest = GizmoManifestV2(id: "user.slow", revision: "1", name: "Slow", origin: .user, operations: [
                .init(id: "run", outputs: [.init(name: "result", type: .text)],
                      execution: .init(runtime: .python, entry: "main.py", config: timeout.map { ["timeoutSeconds": $0] } ?? [:])),
            ])
            return await message("gizmos.stage", .object(["manifest": try .init(encoding: manifest), "files": .object(["main.py": .string("print('hi')")])]))
        }
        let tooLong = try await staged(.number(999_999))
        XCTAssertEqual(tooLong, "operation \"run\": config.timeoutSeconds is 999999, above the maximum of 900 seconds. Use 5 to 900, or omit it for the default 120, and call gizmos_stage again.")
        let tooShort = try await staged(.number(1))
        XCTAssertEqual(tooShort, "operation \"run\": config.timeoutSeconds is 1, below the minimum of 5 seconds. Use 5 to 900, or omit it for the default 120, and call gizmos_stage again.")
        let text = try await staged(.string("60"))
        XCTAssertEqual(text, "operation \"run\": config.timeoutSeconds is \"60\", not a number of seconds. Use 5 to 900, or omit it for the default 120, and call gizmos_stage again.")
        let atMaximum = try await staged(.number(900))
        XCTAssertEqual(atMaximum, "no error")
        let omitted = try await staged(nil)
        XCTAssertEqual(omitted, "no error")

        let schema = try XCTUnwrap(GizmoWireSchemaV2.value()["$defs"]?["GizmoExecutionV2"]?["properties"]?["config"]?["properties"]?["timeoutSeconds"])
        XCTAssertEqual(schema["default"], .number(Double(GizmoPythonExecutor.defaultTimeoutSeconds)))
        XCTAssertEqual(schema["minimum"], .number(Double(GizmoPythonExecutor.minimumTimeoutSeconds)))
        XCTAssertEqual(schema["maximum"], .number(Double(GizmoPythonExecutor.maximumTimeoutSeconds)))
        XCTAssertEqual(GizmoPythonExecutor.timeoutSeconds(nil), 120)
        XCTAssertEqual(GizmoPythonExecutor.timeoutSeconds(999_999), 900, "a package saved before the check still runs, capped")
    }

    // F38: artifacts_read sent the value in artifact.value and again in value, and a path
    // read still sent the whole artifact beside the part it named.
    func testArtifactReadSendsTheValueOnce() async throws {
        let rows = (0..<2_000).map { GizmoTableRowV2(id: "r\($0)", values: ["text": .string(String(repeating: "y", count: 200))]) }
        let table = try GizmoValueV2(encoding: GizmoTableValueV2(columns: [.init(name: "text", type: .text)], rows: rows))
        let bulk = try platform.artifacts.publish(type: .table, value: table,
            producer: .init(runID: "run", gizmoID: "user.bulk", gizmoRevision: "1", outputName: "table"))
        try host.attach([.init(id: bulk.id)], to: "mcp")
        let valueBytes = try JSONEncoder().encode(table).count

        let whole = try await host.handle("artifacts.read", params: .object(["id": .string(bulk.id)]), sessionID: "mcp")
        XCTAssertEqual(whole["value"], table)
        XCTAssertNil(whole["artifact"]?["value"])
        XCTAssertEqual(whole["artifact"]?["type"], .string("table"))
        XCTAssertEqual(whole["artifact"]?["producer"]?["gizmoID"], .string("user.bulk"))
        XCTAssertLessThan(try JSONEncoder().encode(whole).count, valueBytes + 1_000)

        let cell = try await host.handle("artifacts.read", params: .object(["reference": .object([
            "id": .string(bulk.id), "path": .array([.string("rows"), .string("r7"), .string("values"), .string("text")]),
        ])]), sessionID: "mcp")
        XCTAssertEqual(cell["value"], .string(String(repeating: "y", count: 200)))
        XCTAssertLessThan(try JSONEncoder().encode(cell).count, 1_000, "a path reads a small part of a big artifact small")
    }

    // N10 and the F19 gap: the summary hid defaults and labels, and left deleted gizmos out.
    func testSummaryListCarriesDefaultsLabelsReachabilityAndDeletedGizmos() async throws {
        var manifest = try install("user.explain")
        manifest.operations[0].inputs.append(.init(name: "language", type: .text, label: "Language", defaultValue: .string("English")))
        manifest.revision = "2"
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        try install("user.gone")
        _ = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(0), "operations": .array([
            .object(["op": .string("setRingSlot"), "path": .array([]), "index": .number(0), "item": .object(["kind": .string("gizmo"), "id": .string("user.explain")])]),
        ])]), sessionID: "mcp")
        _ = try await host.handle("gizmos.delete", params: .object(["gizmoID": .string("user.gone"), "expectedActiveRevision": .string("1"), "expectedWorkspaceRevision": .number(1)]), sessionID: "mcp")

        let listed = try await host.handle("gizmos.list", params: .object([:]), sessionID: "mcp")
        XCTAssertEqual(listed["gizmos"]?.arrayValue?.compactMap { $0["id"]?.stringValue }, ["user.explain"],
                       "a deleted gizmo is left out unless asked for: tombstones were 89% of an 87K list (tester1 round 10 N6)")
        XCTAssertEqual(listed["deletedOmitted"], .number(1))
        XCTAssertEqual(listed["next"], .string("1 deleted gizmo is not listed. gizmos_list with includeDeleted true lists it with the revisions gizmos_restore can bring back."))
        let everything = try await host.handle("gizmos.list", params: .object(["includeDeleted": .bool(true)]), sessionID: "mcp")
        XCTAssertNil(everything["deletedOmitted"])
        XCTAssertNil(everything["next"])
        let entries = Dictionary(uniqueKeysWithValues: (everything["gizmos"]?.arrayValue ?? []).map { ($0["id"]?.stringValue ?? "", $0) })
        let language = try XCTUnwrap(entries["user.explain"]?["operations"]?.arrayValue?.first?["inputs"]?.arrayValue?.last)
        XCTAssertEqual(language["required"], .bool(false), "a default makes the input optional in practice")
        XCTAssertEqual(language["defaultValue"], .string("English"))
        XCTAssertEqual(language["label"], .string("Language"))
        XCTAssertEqual(entries["user.explain"]?["reachable"], .bool(true))
        XCTAssertEqual(entries["user.explain"]?["enabled"], .bool(true))
        XCTAssertEqual(entries["user.gone"]?["deleted"], .bool(true))
        XCTAssertEqual(entries["user.gone"]?["reachable"], .bool(false))
        XCTAssertEqual(entries["user.gone"]?["availableRevisions"], .array([.string("1")]))
        XCTAssertNil(entries["user.explain"]?["deleted"])
    }

    // F3–F7, F10: what the guide and the results must say, read the way a stranger reads them.
    func testTheGuideAnswersWhatAStrangerHadToGuess() async throws {
        let guide = MCPInstructions.text
        for sentence in [
            "id is yours to choose and the server never renames it", "revision is a label you choose", "origin is \"user\" for anything you make",
            "execution.trusted-local is implied by runtime python", "input.<acquisition> by an input's acquisition list", "network.http) is informational",
            "screenshotText = a screen area read by OCR, as text", "A run over MCP is headless: nothing that needs the person or their screen is acquired and no result window or panel opens; locale and power, which ask nobody, are read as on the Mac",
            "onMount runs when the app is shown", "every refreshIntervalSeconds (1…86400) while shown", "never add a refresh button or a refresh action", "only an app can be placed on an edge",
            "onClipboardChange runs once per change of the clipboard while the app is installed and placed on the ring or an edge, shown or not, with the capabilities already approved for it; its operation's inputs named text (the copied text), changeCount (a number), image (the copied picture as a PNG file that lasts the run; retain true keeps it, and its artifact's path is what the state may hold) and file (the copied file, as one record",
            "config.timeoutSeconds is the one python config key: the seconds before the script is stopped, default 120, from 5 to at most 900",
            // tester1 round 11 N1: no instruction can supply today's weekday.
            // Round 13 N1: told it, a model still counted to "on Monday" wrong.
            "Every prompt is told the current local date, weekday, time and time zone before its instruction, then today and the next seven days each with its weekday",
            // tester1 round 14 R1: "next Friday" was read as the first Friday and as the one after it.
            "resolve the same on any model (\"next Friday\" is the first Friday after today)",
            // tester1 round 15: requests 1 and 2 chose replace without knowing what it does over a read-only page.
            "Gizmate cannot see whether the paste landed: over text the person cannot edit there (a web page, a PDF, a sent message) nothing changes and nothing says so: the deliveries entry still says delivered",
            // tester1 round 15 N3: a table-fed model added a date the bullets did not give.
            "The prompt is also told these are context for a date the person wrote, never something to add",
            "config.titleKey", "config.emptyText", "config.placeholder", "gizmos_activate installs the exact draft",
            // tester1 round 10 N6: tombstones are left out of the list unless asked for.
            "counted in deletedOmitted; gizmos_list with includeDeleted true lists it",
            // A tombstone was forever: 160 of them after one day of testing.
            "A deleted gizmo keeps its revisions for seven days (expiresAt, on the list and on inspect, says until when)",
            "gizmos_delete with purge true removes the revisions at once, for a gizmo nobody will restore",
            "On a gizmo already deleted, or staged and never activated, purge takes gizmoID alone",
            // tester1 round 12, request 2: the Wi-Fi name needs Location permission, which a menu bar tool does not ask for.
            "Not in the catalog, on purpose: the Wi-Fi network's name, which macOS gives only to an app holding Location permission",
            "a request for it is not built, and the reply says so by name",
            // tester1 round 3, request 7: a clipboard list keeps passwords too, and nothing said so.
            "keeps everything the person copies or shows, passwords included; its name or summary must say so with the word \"passwords\", and staging refuses one that does not",
        ] {
            XCTAssertTrue(guide.contains(sentence), "initialize instructions say: \(sentence)")
        }
        XCTAssertFalse(guide.contains("ready card"), "the removed builder's language is gone (F5)")
        XCTAssertFalse(guide.contains("agent_finish"))

        let capabilities = try await host.handle("capabilities.list", params: .object([:]), sessionID: "mcp")
        let components = try await host.handle("components.list", params: .object([:]), sessionID: "mcp")
        XCTAssertEqual(capabilities["guide"], .string(MCPInstructions.guidePointer), "sent once, referenced twice (F7)")
        XCTAssertEqual(components["guide"], capabilities["guide"])
        XCTAssertEqual(capabilities["permissions"]?["input.selection"]?.stringValue?.hasPrefix("Read the text selected"), true, "F4")

        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: GizmoManifestV2(
            id: "user.next", revision: "1", name: "Next", origin: .user,
            operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "x"))])), "files": .object([:])]), sessionID: "mcp")
        let next = try XCTUnwrap(staged["next"]?.stringValue)
        XCTAssertTrue(next.contains("gizmos_run") && next.contains("gizmos_activate") && next.contains("expectedActiveRevision") && next.contains("workspace_apply"), next)
        XCTAssertFalse(next.contains("ready card") || next.contains("gizmos.run"), "F10: \(next)")
    }

    // F18 nit: on delete and restore the parameter is expectedWorkspaceRevision.
    func testStaleWorkspaceOnDeleteNamesItsOwnParameter() async throws {
        try install("user.x")
        let text = await message("gizmos.delete", .object(["gizmoID": .string("user.x"), "expectedActiveRevision": .string("1"), "expectedWorkspaceRevision": .number(9)]))
        XCTAssertEqual(text, "The workspace is at revision 0, not 9. Call workspace_inspect and retry with its revision as expectedWorkspaceRevision.")
        let apply = await message("workspace.apply", .object(["expectedRevision": .number(9), "operations": .array([])]))
        XCTAssertEqual(apply, "The workspace is at revision 0, not 9. Call workspace_inspect and retry with its revision as expectedRevision.")
    }
}
