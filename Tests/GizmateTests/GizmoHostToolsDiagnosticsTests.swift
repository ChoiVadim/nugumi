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

    // tester2: a schema-valid partial override failed to decode ("usesVoice: No value
    // associated with key…") before the stale check; the stale check itself said only
    // "The workspace changed while the operation was running."
    func testPartialOverrideDecodesAndAStaleWorkspaceNamesTheRevisionAndTheNextCall() async throws {
        try install(manifest())
        let override: GizmoValueV2 = .object(["op": .string("setOverride"), "gizmoID": .string("user.diag"), "override": .object(["name": .string("Short")])])

        let stale = await message("workspace.apply", .object(["expectedRevision": .number(7), "operations": .array([override])]))
        XCTAssertEqual(stale, "The workspace is at revision 0, not 7. Call workspace_inspect and retry with its revision as expectedRevision.")

        let applied = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(0), "operations": .array([override])]), sessionID: "mcp")
        XCTAssertEqual(applied["revision"], .number(1))
        XCTAssertEqual(applied["overrides"]?["user.diag"]?["name"], .string("Short"))
        XCTAssertEqual(applied["overrides"]?["user.diag"]?["usesVoice"], .bool(true), "unsent flags keep their defaults")

        let shortcut: GizmoValueV2 = .object(["op": .string("setShortcut"), "gizmoID": .string("user.diag"), "shortcut": .object(["kind": .string("combo")])])
        let malformed = await message("workspace.apply", .object(["expectedRevision": .number(1), "operations": .array([override, shortcut])]))
        XCTAssertEqual(malformed, "$.operations[1].shortcut.keyCode: Required field is missing. The operation shapes are in workspace_apply's input schema.")
    }

    func testStaleActiveRevisionNamesBothRevisionsAndTheInspectCall() async throws {
        try install(manifest())
        let stale = await message("gizmos.delete", .object([
            "gizmoID": .string("user.diag"), "expectedActiveRevision": .string("7"), "expectedWorkspaceRevision": .number(0),
        ]))
        XCTAssertEqual(stale, "The active revision is \"1\", not \"7\". Call gizmos_inspect and retry with its activeRevision as expectedActiveRevision.")
    }

    // tester2: inputs {source: "text"} → "source: Expected to decode Dictionary<String, Any> but found a string instead."
    func testBareRunInputIsAnsweredWithTheBindingShape() async throws {
        try install(manifest())
        let bare = await message("gizmos.run", .object(["gizmoID": .string("user.diag"), "inputs": .object(["source": .string("Some text")])]))
        XCTAssertEqual(bare, "inputs.source must be a binding, not a bare value: {\"kind\":\"inline\",\"value\":<the JSON value>} or {\"kind\":\"artifact\",\"artifact\":{\"id\":<artifact id>}}. Call gizmos_run again with the value wrapped.")

        let badKind = await message("gizmos.run", .object(["gizmoID": .string("user.diag"), "inputs": .object(["source": .object(["kind": .string("magic"), "value": .string("x")])])]))
        XCTAssertEqual(badKind, "$.inputs.source.kind: Expected one of inline, artifact but found \"magic\". Call gizmos_run again with the binding fixed.")

        let unknown = await message("gizmos.run", .object(["gizmoID": .string("user.diag"), "inputs": .object(["banana": .object(["kind": .string("inline"), "value": .number(1)])])]))
        XCTAssertEqual(unknown, "operation \"run\" of user.diag has no input \"banana\"; its inputs are source, extra. Call gizmos_run again with those names.")
    }

    // tester2: restore re-activated revision 2 with the slot still empty and said nothing.
    func testActivateAndRestoreSayWhenTheGizmoLivesNowhere() async throws {
        let stage = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest()), "files": .object([:])]), sessionID: "mcp")
        let draftID = try XCTUnwrap(stage["draftID"]?.stringValue)
        try platform.packages.recordPreview(draftID, runID: "preview", succeeded: true)
        let activated = try await host.handle("gizmos.activate", params: .object(["draftID": .string(draftID), "fingerprint": try XCTUnwrap(stage["fingerprint"])]), sessionID: "mcp")
        XCTAssertEqual(activated["reachable"], .bool(false))
        XCTAssertEqual(activated["next"], .string("user.diag is installed but on no ring slot and no edge, so nobody can reach it. Call workspace_inspect, then workspace_apply at its revision with setRingSlot or setEdge."))

        _ = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(0), "operations": .array([
            .object(["op": .string("setRingSlot"), "path": .array([]), "index": .number(0), "item": .object(["kind": .string("gizmo"), "id": .string("user.diag")])]),
        ])]), sessionID: "mcp")
        let deleted = try await host.handle("gizmos.delete", params: .object([
            "gizmoID": .string("user.diag"), "expectedActiveRevision": .string("1"), "expectedWorkspaceRevision": .number(1),
        ]), sessionID: "mcp")
        let restored = try await host.handle("gizmos.restore", params: .object([
            "gizmoID": .string("user.diag"), "revision": .string("1"), "expectedWorkspaceRevision": deleted["workspace"]?["revision"] ?? .null,
        ]), sessionID: "mcp")
        XCTAssertEqual(restored["items"]?.arrayValue?.first?["activeRevision"], .string("1"))
        XCTAssertEqual(restored["reachable"], .bool(true), "restore puts the gizmo back in the slot delete emptied")
        XCTAssertNil(restored["next"])
        XCTAssertEqual(restored["workspace"]?["revision"], .number(3))

        let restage = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: { var m = manifest(); m.revision = "2"; return m }()), "files": .object([:])]), sessionID: "mcp")
        let secondDraft = try XCTUnwrap(restage["draftID"]?.stringValue)
        try platform.packages.recordPreview(secondDraft, runID: "preview-2", succeeded: true)
        let replaced = try await host.handle("gizmos.activate", params: .object([
            "draftID": .string(secondDraft), "fingerprint": try XCTUnwrap(restage["fingerprint"]), "expectedActiveRevision": .string("1"),
        ]), sessionID: "mcp")
        XCTAssertEqual(replaced["reachable"], .bool(true), "a placed gizmo keeps its place across revisions")
        XCTAssertNil(replaced["next"])

        try install(manifest(id: "user.nowhere"))
        _ = try await host.handle("gizmos.delete", params: .object(["gizmoID": .string("user.nowhere"), "expectedActiveRevision": .string("1"), "expectedWorkspaceRevision": .number(3)]), sessionID: "mcp")
        let nowhere = try await host.handle("gizmos.restore", params: .object(["gizmoID": .string("user.nowhere"), "revision": .string("1"), "expectedWorkspaceRevision": .number(4)]), sessionID: "mcp")
        XCTAssertEqual(nowhere["reachable"], .bool(false), "it had no place to go back to")
        XCTAssertEqual(nowhere["next"], .string("user.nowhere is installed but on no ring slot and no edge, so nobody can reach it. Call workspace_inspect, then workspace_apply at its revision with setRingSlot or setEdge."))
    }

    private var counter: GizmoStateDefinitionV2 { .init(defaultValue: .object(["count": .number(0)])) }

    // tester2 finding 6: the losing racer got "This item changed while the operation was
    // running. The result was kept in its run history."
    func testStateConflictNamesBothRevisionsAndTheReadCall() async throws {
        try install(manifest(state: counter))
        let first = try await host.handle("state.update", params: .object(["gizmoID": .string("user.diag"), "expectedRevision": .number(0), "value": .object(["count": .number(10)])]), sessionID: "mcp")
        XCTAssertEqual(first["revision"], .number(1))
        let second = await message("state.update", .object(["gizmoID": .string("user.diag"), "expectedRevision": .number(0), "value": .object(["count": .number(20)])]))
        XCTAssertEqual(second, "The state is at revision 1, not 0. Call state_read and retry with its revision as expectedRevision.")
    }

    // tester1 F16: a mistyped instanceID read back as a brand new empty instance.
    func testStateReadRefusesAnUnknownInstanceAndNamesTheOnesThatExist() async throws {
        try install(manifest(state: counter))
        let fresh = try await host.handle("state.read", params: .object(["gizmoID": .string("user.diag")]), sessionID: "mcp")
        XCTAssertEqual(fresh["revision"], .number(0), "default exists from the first read")
        let typo = await message("state.read", .object(["gizmoID": .string("user.diag"), "instanceID": .string("defualt")]))
        XCTAssertEqual(typo, "No state instance \"defualt\" exists for user.diag. Instances: \"default\". Omit instanceID for \"default\", or call state_update with instanceID \"defualt\" at expectedRevision 0 to create it.")
        let typoUpdate = await message("state.update", .object(["gizmoID": .string("user.diag"), "instanceID": .string("defualt"), "expectedRevision": .number(3), "value": .object(["count": .number(1)])]))
        XCTAssertTrue(typoUpdate.hasPrefix("No state instance \"defualt\" exists for user.diag."), typoUpdate)

        let created = try await host.handle("state.update", params: .object(["gizmoID": .string("user.diag"), "instanceID": .string("shared"), "expectedRevision": .number(0), "value": .object(["count": .number(5)])]), sessionID: "mcp")
        XCTAssertEqual(created["revision"], .number(1))
        let again = await message("state.read", .object(["gizmoID": .string("user.diag"), "instanceID": .string("defualt")]))
        XCTAssertTrue(again.contains("Instances: \"default\", \"shared\"."), again)
    }

    // tester1 F16: every MCP instance was forced under an mcp: prefix, so the edge's state was out of reach.
    func testMCPReadsTheStateTheSurfaceShows() async throws {
        let installed = manifest(state: counter)
        try install(installed)
        let surface = GizmoSurfaceModel(platform: platform, manifest: installed)
        _ = try platform.states.update(instanceID: surface.instanceID, expectedRevision: 0, value: .object(["count": .number(7)]), definition: counter)
        let read = try await host.handle("state.read", params: .object(["gizmoID": .string("user.diag")]), sessionID: "mcp")
        XCTAssertEqual(read["instanceID"], .string(surface.instanceID))
        XCTAssertEqual(read["value"]?["count"], .number(7))
    }

    private func stage(_ manifest: GizmoManifestV2, preview: Bool = true) async throws -> (draftID: String, fingerprint: GizmoValueV2) {
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object([:])]), sessionID: "mcp")
        let draftID = try XCTUnwrap(staged["draftID"]?.stringValue)
        if preview { try platform.packages.recordPreview(draftID, runID: "preview", succeeded: true) }
        return (draftID, try XCTUnwrap(staged["fingerprint"]))
    }

    // tester1 F18: a missing, malformed or stale token blamed "a concurrent change".
    func testActivateTokensNameTheValueTheyExpected() async throws {
        try install(manifest())
        var next = manifest(); next.revision = "2"
        let draft = try await stage(next)
        let omitted = await message("gizmos.activate", .object(["draftID": .string(draft.draftID), "fingerprint": draft.fingerprint]))
        XCTAssertEqual(omitted, "The gizmo is installed at active revision \"1\"; pass expectedActiveRevision \"1\" to replace it.")
        let bogus = await message("gizmos.activate", .object(["draftID": .string(draft.draftID), "fingerprint": draft.fingerprint, "expectedActiveRevision": .string("bogus")]))
        XCTAssertEqual(bogus, "The active revision is \"1\", not \"bogus\". Call gizmos_inspect and retry with its activeRevision as expectedActiveRevision.")
        let fingerprint = await message("gizmos.activate", .object(["draftID": .string(draft.draftID), "fingerprint": .string("0000"), "expectedActiveRevision": .string("1")]))
        XCTAssertEqual(fingerprint, "The fingerprint does not match draft \(draft.draftID). Pass the fingerprint gizmos_stage returned for it.")
        let unpreviewed = try await stage({ var m = manifest(); m.revision = "3"; return m }(), preview: false)
        let preview = await message("gizmos.activate", .object(["draftID": .string(unpreviewed.draftID), "fingerprint": unpreviewed.fingerprint, "expectedActiveRevision": .string("1")]))
        XCTAssertEqual(preview, "Run a successful preview before activating: call gizmos_run with draftID \(unpreviewed.draftID) first.")
        // tester1 round 6 N5: a passing preview, then a deliberate failing one, then activate.
        platform.promptExecutor = { context in
            guard context.inputs["source"]?.stringValue != "about a hundred bucks" else {
                throw GizmoPlatformError.execution("Script exited with status 1.\nNo amount found in “about a hundred bucks”.")
            }
            return .init(outputs: ["result": .string("₩35,356")])
        }
        func previewDraft(_ source: String) async -> String {
            await message("gizmos.run", .object(["gizmoID": .string("user.diag"), "draftID": .string(unpreviewed.draftID),
                                                 "inputs": .object(["source": .object(["kind": .string("inline"), "value": .string(source)])])]))
        }
        let passed = await previewDraft("$25.99")
        XCTAssertEqual(passed, "no error")
        _ = await previewDraft("about a hundred bucks")
        let runID = try XCTUnwrap(platform.packages.drafts.first { $0.id == unpreviewed.draftID }?.previewRunID)
        let failed = await message("gizmos.activate", .object(["draftID": .string(unpreviewed.draftID), "fingerprint": unpreviewed.fingerprint, "expectedActiveRevision": .string("1")]))
        XCTAssertEqual(failed, "The latest preview of draft \(unpreviewed.draftID) failed (run \(runID): Script exited with status 1.), and activation needs the latest preview of this exact draft to pass; earlier passing previews do not count. Call gizmos_run with draftID \(unpreviewed.draftID) and inputs it succeeds on, then gizmos_activate again.")
        let fresh = try await stage(manifest(id: "user.new"))
        let surplus = await message("gizmos.activate", .object(["draftID": .string(fresh.draftID), "fingerprint": fresh.fingerprint, "expectedActiveRevision": .string("1")]))
        XCTAssertEqual(surplus, "The gizmo is not installed; omit expectedActiveRevision.")
    }

    // tester1 round 6, request 6: an apply chained after a refused activation read
    // "No gizmo r6.date-rename exists." for the gizmo just staged.
    func testPlacingAStagedGizmoNamesTheActivationItStillNeeds() async throws {
        let draft = try await stage(manifest(id: "user.rename"))
        let fingerprint = try XCTUnwrap(draft.fingerprint.stringValue)
        let placed = await message("workspace.apply", .object(["expectedRevision": .number(0), "operations": .array([
            .object(["op": .string("setRingSlot"), "path": .array([]), "index": .number(0), "item": .object(["kind": .string("gizmo"), "id": .string("user.rename")])]),
        ])]))
        XCTAssertEqual(placed, "user.rename is staged as draft \(draft.draftID) and not installed, and only an installed gizmo can be placed. Call gizmos_activate with draftID \(draft.draftID) and fingerprint \(fingerprint), then workspace_apply again.")
        let unknown = await message("workspace.apply", .object(["expectedRevision": .number(0), "operations": .array([
            .object(["op": .string("setRingSlot"), "path": .array([]), "index": .number(0), "item": .object(["kind": .string("gizmo"), "id": .string("user.never")])]),
        ])]))
        XCTAssertEqual(unknown, "No gizmo user.never exists. gizmos_list names the installed ones.")
    }

    // tester1 F22: repeating a successful activate said only "The staged gizmo is unavailable."
    func testConsumedDraftSaysWhatItBecame() async throws {
        let draft = try await stage(manifest())
        _ = try await host.handle("gizmos.activate", params: .object(["draftID": .string(draft.draftID), "fingerprint": draft.fingerprint]), sessionID: "mcp")
        let again = await message("gizmos.activate", .object(["draftID": .string(draft.draftID), "fingerprint": draft.fingerprint, "expectedActiveRevision": .string("1")]))
        XCTAssertEqual(again, "Draft \(draft.draftID) was already activated as user.diag revision \"1\". Call gizmos_inspect to see it, or gizmos_stage to change it.")
        let never = await message("gizmos.activate", .object(["draftID": .string("NOPE"), "fingerprint": .string("x")]))
        XCTAssertEqual(never, "Draft NOPE is not staged. Activation consumes a draft; call gizmos_stage for a new one.")
    }

    // tester1 F21: restore rolled an active gizmo back with no active-revision check.
    func testRestoreOfAnActiveGizmoRequiresItsActiveRevision() async throws {
        try install(manifest())
        var next = manifest(); next.revision = "2"
        try install(next)
        let unguarded = await message("gizmos.restore", .object(["gizmoID": .string("user.diag"), "revision": .string("1"), "expectedWorkspaceRevision": .number(0)]))
        XCTAssertEqual(unguarded, "The gizmo is installed at active revision \"2\"; pass expectedActiveRevision \"2\" to replace it.")
        let stale = await message("gizmos.restore", .object(["gizmoID": .string("user.diag"), "revision": .string("1"), "expectedWorkspaceRevision": .number(0), "expectedActiveRevision": .string("1")]))
        XCTAssertEqual(stale, "The active revision is \"2\", not \"1\". Call gizmos_inspect and retry with its activeRevision as expectedActiveRevision.")
        let rolled = try await host.handle("gizmos.restore", params: .object(["gizmoID": .string("user.diag"), "revision": .string("1"), "expectedWorkspaceRevision": .number(0), "expectedActiveRevision": .string("2")]), sessionID: "mcp")
        XCTAssertEqual(rolled["items"]?.arrayValue?.first?["activeRevision"], .string("1"))
    }

    // tester1 F19 and F20: after delete nothing said which revision was restorable, a
    // wrong one leaked a Foundation file error, and restore left the slots empty.
    func testDeletedGizmoCanBeInspectedAndRestoredToWhereItWas() async throws {
        // Apps, because an edge takes apps only.
        for id in ["user.diag", "user.other"] {
            var app = manifest(id: id)
            app.experience = .app
            app.views = [.init(id: "v", component: "text")]
            try install(app)
        }
        let combo: GizmoValueV2 = .object(["kind": .string("combo"), "keyCode": .number(1), "modifiers": .number(0)])
        _ = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(0), "operations": .array([
            .object(["op": .string("setRingSlot"), "path": .array([]), "index": .number(2), "item": .object(["kind": .string("gizmo"), "id": .string("user.diag")])]),
            .object(["op": .string("setEdge"), "edge": .string("right"), "gizmoIDs": .array([.string("user.other"), .string("user.diag")])]),
            .object(["op": .string("setDismissal"), "gizmoID": .string("user.diag"), "dismissal": .string("autoHide")]),
            .object(["op": .string("setShortcut"), "gizmoID": .string("user.diag"), "shortcut": combo]),
            .object(["op": .string("setOverride"), "gizmoID": .string("user.diag"), "override": .object(["name": .string("Mine")])]),
        ])]), sessionID: "mcp")
        let deleted = try await host.handle("gizmos.delete", params: .object([
            "gizmoID": .string("user.diag"), "expectedActiveRevision": .string("1"), "expectedWorkspaceRevision": .number(1),
        ]), sessionID: "mcp")
        XCTAssertEqual(deleted["workspace"]?["revision"], .number(2))

        let inspected = try await host.handle("gizmos.inspect", params: .object(["gizmoID": .string("user.diag")]), sessionID: "mcp")
        XCTAssertEqual(inspected["deleted"], .bool(true))
        XCTAssertEqual(inspected["activeRevision"], .null)
        XCTAssertEqual(inspected["availableRevisions"], .array([.string("1")]))
        XCTAssertEqual(inspected["workspaceRevision"], .number(2))
        let expires = try XCTUnwrap(inspected["expiresAt"]?.stringValue)
        XCTAssertEqual(inspected["next"], .string("user.diag is deleted, and its revisions are kept until \(expires). Call gizmos_restore with one of availableRevisions at workspaceRevision to bring it back before then."))
        let unknown = await message("gizmos.inspect", .object(["gizmoID": .string("user.never")]))
        XCTAssertEqual(unknown, "No gizmo user.never exists. gizmos_list names the installed ones.")

        let noRevision = await message("gizmos.restore", .object(["gizmoID": .string("user.diag"), "expectedWorkspaceRevision": .number(2)]))
        XCTAssertEqual(noRevision, "Choose a revision to restore user.diag; retained: \"1\". Call gizmos_restore again with revision.")
        let wrongRevision = await message("gizmos.restore", .object(["gizmoID": .string("user.diag"), "revision": .string("7"), "expectedWorkspaceRevision": .number(2)]))
        XCTAssertEqual(wrongRevision, "user.diag has no retained revision \"7\"; retained: \"1\". Call gizmos_restore again with one of them.")

        let restored = try await host.handle("gizmos.restore", params: .object(["gizmoID": .string("user.diag"), "revision": .string("1"), "expectedWorkspaceRevision": .number(2)]), sessionID: "mcp")
        XCTAssertEqual(restored["reachable"], .bool(true))
        XCTAssertNil(restored["next"])
        let workspace = try XCTUnwrap(restored["workspace"]).decode(GizmoWorkspaceV1.self)
        XCTAssertEqual(workspace.revision, 3)
        XCTAssertEqual(workspace.ring.slots[2], .gizmo("user.diag"))
        XCTAssertEqual(workspace.edges.right, ["user.other", "user.diag"])
        XCTAssertEqual(workspace.edges.dismissalByGizmo["user.diag"], .autoHide)
        XCTAssertEqual(workspace.shortcuts["user.diag"]?.keyCode, 1)
        XCTAssertEqual(workspace.overrides["user.diag"]?.name, "Mine")

        // A slot taken since is left alone; the free edge is still rejoined.
        _ = try await host.handle("gizmos.delete", params: .object(["gizmoID": .string("user.diag"), "expectedActiveRevision": .string("1"), "expectedWorkspaceRevision": .number(3)]), sessionID: "mcp")
        _ = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(4), "operations": .array([
            .object(["op": .string("setRingSlot"), "path": .array([]), "index": .number(2), "item": .object(["kind": .string("gizmo"), "id": .string("user.other")])]),
        ])]), sessionID: "mcp")
        let partial = try await host.handle("gizmos.restore", params: .object(["gizmoID": .string("user.diag"), "revision": .string("1"), "expectedWorkspaceRevision": .number(5)]), sessionID: "mcp")
        let after = try XCTUnwrap(partial["workspace"]).decode(GizmoWorkspaceV1.self)
        XCTAssertEqual(after.ring.slots[2], .gizmo("user.other"))
        XCTAssertEqual(after.edges.right, ["user.other", "user.diag"])
        XCTAssertEqual(partial["reachable"], .bool(true))
    }

    // tester1 F25: a draft of another gizmo read as a revision collision, a missing
    // artifact as a consent grant, and a wrong-type value named no type.
    func testRunArgumentErrorsNameTheActualProblem() async throws {
        try install(manifest())
        try install(manifest(id: "user.other"))
        let draft = try await stage({ var m = manifest(id: "user.other"); m.revision = "2"; return m }(), preview: false)
        let otherDraft = await message("gizmos.run", .object(["gizmoID": .string("user.diag"), "draftID": .string(draft.draftID), "inputs": .object([:])]))
        XCTAssertEqual(otherDraft, "Draft \(draft.draftID) belongs to user.other. Call gizmos_run again with gizmoID user.other.")
        let noDraft = await message("gizmos.run", .object(["gizmoID": .string("user.diag"), "draftID": .string("GONE")]))
        XCTAssertEqual(noDraft, "Draft GONE is not staged. Activation consumes a draft; call gizmos_stage for a new one.")
        let operation = await message("gizmos.run", .object(["gizmoID": .string("user.diag"), "operationID": .string("nope")]))
        XCTAssertEqual(operation, "user.diag has no operation \"nope\"; its operations are run. Call gizmos_run again with one of them.")
        let missingArtifact = await message("gizmos.run", .object(["gizmoID": .string("user.diag"), "inputs": .object([
            "source": .object(["kind": .string("artifact"), "artifact": .object(["id": .string("00000000-0000-0000-0000-000000000000")])]),
        ])]))
        XCTAssertEqual(missingArtifact, "No artifact 00000000-0000-0000-0000-000000000000 exists. artifacts_list names the ones this session can use.")
        let number = await message("gizmos.run", .object(["gizmoID": .string("user.diag"), "inputs": .object(["source": .object(["kind": .string("inline"), "value": .number(12345)])])]))
        XCTAssertEqual(number, "input \"source\" of operation \"run\" expects text; got a number 12345. Call gizmos_run again with a text value.")

        let producer = GizmoArtifactProducerV2(runID: "run", gizmoID: "user.diag", gizmoRevision: "1", outputName: "table")
        let table = GizmoTableValueV2(columns: [.init(name: "n", type: .number)], rows: [.init(id: "words", values: ["n": .number(1)])])
        let published = try platform.artifacts.publish(type: .table, value: .init(encoding: table), producer: producer)
        try host.attach([.init(id: published.id)], to: "mcp")
        let mismatch = await message("gizmos.run", .object(["gizmoID": .string("user.diag"), "inputs": .object([
            "source": .object(["kind": .string("artifact"), "artifact": .object(["id": .string(published.id)])]),
        ])]))
        XCTAssertEqual(mismatch, "input \"source\" of operation \"run\" expects text; artifact \(published.id) is table. Call gizmos_run again with a matching value.")
    }

    // tester1 F24: a run with no binding for an acquired input never returned, and
    // the person was left a window "Waiting for input…" that no agent can answer.
    // A run over MCP is headless: it fails before it starts and asks the Mac for nothing.
    func testHeadlessRunNamesItsUnboundInputsAndAsksTheMacForNothing() async throws {
        var acquired = manifest()
        acquired.operations[0].inputs[0].acquisition = ["selection", "ask"]
        acquired.operations[0].inputs.append(.init(name: "picture", type: .image, multiple: true))
        try install(acquired)
        var asked: [String] = []
        platform.acquire = { port in asked.append("acquire " + port.name); return .init(value: .string("from the Mac")) }
        platform.authorize = { _, capabilities in asked.append("authorize " + capabilities.sorted().joined(separator: ", ")); return true }
        platform.promptExecutor = { context in .init(outputs: ["result": context.inputs["source"] ?? .null]) }

        let text = await message("gizmos.run", .object(["gizmoID": .string("user.diag")]))
        XCTAssertEqual(text, "operation \"run\" of user.diag needs inputs \"source\" (text; on the Mac it comes from selection, then ask), \"picture\" (an array of image values), and a run over MCP acquires nothing but locale and power. Call gizmos_run again with inputs {\"source\": {\"kind\":\"inline\",\"value\":<text>}, \"picture\": {\"kind\":\"inline\",\"value\":<an array of image values>}}; an artifact binds as {\"kind\":\"artifact\",\"artifact\":{\"id\":<artifact id>}}.")
        XCTAssertEqual(asked, [], "no consent alert, no selection read, no prompt")
        XCTAssertTrue(platform.runs.runs.isEmpty, "no run was started, so none is left waiting")

        // The fixture discriminates: a person's run of the same gizmo does go to the Mac.
        acquired.operations[0].inputs.removeLast()
        acquired.revision = "2"
        try install(acquired)
        let ring = try await platform.run(gizmoID: "user.diag", scope: .init(sessionID: "ring"))
        XCTAssertEqual(ring.status, .succeeded)
        XCTAssertEqual(asked, ["authorize input.selection", "acquire source"])
    }

    // tester1 round 16 N8: the locale asks nobody, so a run over MCP reads it as a ring run
    // does, and an agent no longer guesses ko_KR for a Mac set to en_KR. Every acquisition
    // that needs the person or their screen still fails at once.
    func testHeadlessRunReadsTheLocaleAndNothingThatNeedsThePerson() async throws {
        var located = manifest()
        located.operations[0].inputs = [
            .init(name: "where", type: .record, acquisition: ["locale"]),
            .init(name: "source", type: .text, acquisition: ["selection", "ask"]),
        ]
        try install(located)
        let record: GizmoValueV2 = .object(["identifier": .string("en_KR"), "region": .string("KR"), "temperatureUnit": .string("celsius")])
        var asked: [String] = []
        platform.acquire = { port in
            asked.append("acquire " + port.name + " from " + port.acquisition.joined(separator: ","))
            guard port.acquisition == ["locale"] else { throw GizmoPlatformError.missingInput(port.name) }
            return .init(value: record)
        }
        platform.authorize = { _, capabilities in asked.append("authorize " + capabilities.sorted().joined(separator: ", ")); return true }
        var seen: [String: GizmoValueV2] = [:]
        platform.promptExecutor = { context in seen = context.inputs; return .init(outputs: ["result": .string("ok")]) }

        // Only the port that needs a person is missing; the locale port is not asked for.
        let text = await message("gizmos.run", .object(["gizmoID": .string("user.diag")]))
        XCTAssertEqual(text, "operation \"run\" of user.diag needs input \"source\" (text; on the Mac it comes from selection, then ask), and a run over MCP acquires nothing but locale and power. Call gizmos_run again with inputs {\"source\": {\"kind\":\"inline\",\"value\":<text>}}; an artifact binds as {\"kind\":\"artifact\",\"artifact\":{\"id\":<artifact id>}}.")
        XCTAssertEqual(asked, [], "nothing was read before the refusal")

        let reply = try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string("user.diag"), "inputs": .object(["source": .object(["kind": .string("inline"), "value": .string("bound")])]),
        ]), sessionID: "mcp")
        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"))
        XCTAssertEqual(seen["where"], record, "the locale reached the operation as a ring run's would")
        XCTAssertEqual(seen["source"], .string("bound"))
        XCTAssertEqual(asked, ["acquire where from locale"], "harness consent covers input.locale, so no card; selection was never tried")

        // The fixture discriminates: a locale port bound by the caller is not read from the Mac.
        asked = []
        let passed = try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string("user.diag"), "inputs": .object([
                "source": .object(["kind": .string("inline"), "value": .string("bound")]),
                "where": .object(["kind": .string("inline"), "value": .object(["identifier": .string("fr_FR")])]),
            ]),
        ]), sessionID: "mcp")
        XCTAssertEqual(passed["run"]?["status"], .string("succeeded"))
        XCTAssertEqual(seen["where"], .object(["identifier": .string("fr_FR")]))
        XCTAssertEqual(asked, [])
        XCTAssertEqual(GizmoPlatform.headlessAcquisitions, ["locale", "power"])
    }

    // tester1 N9: calls stalled 67, 138 and 182 seconds, each answering a second after the
    // person clicked a card the agent could not see. Harness consent removed the capability
    // card from MCP runs; the runtime install is the card left, and it is shown, not waited on.
    func testHeadlessPythonRunDoesNotWaitForTheRuntimeInstallCard() async throws {
        let script = GizmoManifestV2(id: "user.script", revision: "1", name: "Script", origin: .user, operations: [
            .init(id: "run", outputs: [.init(name: "result", type: .text)], execution: .init(runtime: .python, entry: "main.py")),
        ])
        let draft = try platform.packages.stage(script, files: ["main.py": Data("print('hi')".utf8)])
        _ = try platform.packages.save(draft.id)
        var requested = 0
        platform.pythonRuntimeReady = { false }
        platform.requestPythonRuntime = { requested += 1 }
        platform.pythonExecutor = { _ in XCTFail("the run started before the runtime existed"); return .init(outputs: [:]) }

        let text = await message("gizmos.run", .object(["gizmoID": .string("user.script")]))
        XCTAssertEqual(text, "Waiting for consent in Gizmate: python gizmos run on the uv runtime, which is not installed yet. A card on the Mac asks the person to install it, and this call does not wait for the answer; call gizmos_run again once they have.")
        XCTAssertEqual(requested, 1, "the card was asked for")
        XCTAssertTrue(platform.runs.runs.isEmpty)

        platform.pythonRuntimeReady = { true }
        platform.pythonExecutor = { _ in .init(outputs: ["result": .string("hi")]) }
        let retried = try await host.handle("gizmos.run", params: .object(["gizmoID": .string("user.script")]), sessionID: "mcp")
        XCTAssertEqual(retried["run"]?["status"], .string("succeeded"), "once installed, the same call runs")
        XCTAssertEqual(requested, 1)
    }

    // tester1 F37: a wrong revision or path said the artifact was gone.
    func testArtifactReadErrorsNameTheRevisionAndThePath() async throws {
        let producer = GizmoArtifactProducerV2(runID: "run", gizmoID: "user.diag", gizmoRevision: "1", outputName: "table")
        let table = GizmoTableValueV2(columns: [.init(name: "n", type: .number)], rows: [.init(id: "words", values: ["n": .number(1)])])
        let published = try platform.artifacts.publish(type: .table, value: .init(encoding: table), producer: producer)
        try host.attach([.init(id: published.id)], to: "mcp")
        let id = published.id
        let revision = await message("artifacts.read", .object(["reference": .object(["id": .string(id), "revision": .string("9")])]))
        XCTAssertEqual(revision, "Artifact \(id) has no revision \"9\"; its latest is \"1\". Call artifacts_read again with that revision or none.")
        let top = await message("artifacts.read", .object(["reference": .object(["id": .string(id), "path": .array([.string("words")])])]))
        XCTAssertEqual(top, "Path \"words\" does not resolve in artifact \(id) (table) at the top level; keys there: columns, rows. Call artifacts_read again with a path from those.")
        let row = await message("artifacts.read", .object(["reference": .object(["id": .string(id), "path": .array([.string("rows"), .string("nope")])])]))
        XCTAssertEqual(row, "Path \"nope\" does not resolve in artifact \(id) (table) at [\"rows\"]; ids there: words. Call artifacts_read again with a path from those.")
        let leaf = await message("artifacts.read", .object(["reference": .object(["id": .string(id), "path": .array([.string("rows"), .string("words"), .string("values"), .string("n"), .string("x")])])]))
        XCTAssertEqual(leaf, "Path \"x\" does not resolve in artifact \(id) (table) at [\"rows\", \"words\", \"values\", \"n\"]; a number has no fields. Call artifacts_read again with a path from those.")
        let cell = try await host.handle("artifacts.read", params: .object(["reference": .object(["id": .string(id), "path": .array([.string("rows"), .string("words"), .string("values"), .string("n")])])]), sessionID: "mcp")
        XCTAssertEqual(cell["value"], .number(1))
        let unknown = await message("artifacts.read", .object(["id": .string("00000000-0000-0000-0000-000000000000")]))
        XCTAssertEqual(unknown, "No artifact 00000000-0000-0000-0000-000000000000 exists. artifacts_list names the ones this session can use.")
    }

    // tester1 F26: "$.execution: Prompt requires…" named no operation, "$.views.bindings"
    // named no view or binding, a missing entry leaked a Foundation error.
    func testValidationErrorsLocateTheOperationTheBindingAndTheFile() async throws {
        func staged(_ manifest: GizmoManifestV2, files: [String: GizmoValueV2] = [:]) async throws -> String {
            await message("gizmos.stage", .object(["manifest": try .init(encoding: manifest), "files": .object(files)]))
        }
        var noInstruction = manifest()
        noInstruction.operations[0].execution = .init(runtime: .prompt)
        let noInstructionText1 = try await staged(noInstruction)
        XCTAssertEqual(noInstructionText1, "$.operations.run.execution: Prompt requires instruction (the system prompt) or entry (a package file holding it), not both")

        var unknownOperation = manifest()
        unknownOperation.views = [.init(id: "v", component: "markdown", bindings: ["content": .init(source: .output, operation: "nope", name: "result")])]
        let unknownOperationText2 = try await staged(unknownOperation)
        XCTAssertEqual(unknownOperationText2, "$.views.v.bindings.content: Unknown operation \"nope\"; operations: run")

        // tester1 round 21: an action on an app with no operations was refused
        // with "operations: " and nothing after it.
        var stateOnly = manifest(state: .init(defaultValue: .object(["word": .string("")])))
        stateOnly.experience = .app
        stateOnly.operations = []
        stateOnly.views = [.init(id: "f", component: "form",
                                 actions: [.init(id: "save", event: "submit", operation: "setWord")],
                                 controls: [.init(id: "word", kind: .text, binding: .init(source: .state, path: ["word"]))])]
        let noOperationsText = try await staged(stateOnly)
        XCTAssertEqual(noOperationsText, "$.views.f.actions.save.operation: Unknown operation \"setWord\": this app declares no operations, so no action or binding can name one. "
            + "Its state is written by a control bound to it (in a form, when the form's button is pressed; in a stack or card, as the person edits) and by state_update, "
            + "and its views show that state; drop the action, or declare the operation it runs")

        var unknownPort = manifest()
        unknownPort.views = [.init(id: "v", component: "markdown", bindings: ["content": .init(source: .output, operation: "run", name: "nope")])]
        let unknownPortText3 = try await staged(unknownPort)
        XCTAssertEqual(unknownPortText3, "$.views.v.bindings.content: Operation \"run\" has no output \"nope\"; outputs: result")

        var python = manifest()
        python.operations[0].execution = .init(runtime: .python, entry: "main.py")
        let pythonText4 = try await staged(python, files: ["other.py": .string("print(1)")])
        XCTAssertEqual(pythonText4, "operation \"run\": entry \"main.py\" is not in files (files: other.py). Call gizmos_stage again with it.")
        let pythonText5 = try await staged(python, files: ["main.py": .string("print(1)"), "../x.txt": .string("")])
        XCTAssertEqual(pythonText5, "\"../x.txt\" is not a safe relative package path: no leading slash, no \"..\", no symlinks, and not a reserved name.")
    }

    // tester1 F27: "$: Expected number data" and "$: String exceeds the maximum size" named
    // neither the output, the limit, nor whose value it was.
    func testToolResultErrorsNameTheOutputTheLimitAndTheValue() async throws {
        try install(manifest())
        let source: GizmoValueV2 = .object(["source": .object(["kind": .string("inline"), "value": .string("x")])])
        platform.promptExecutor = { _ in .init(outputs: ["result": .number(1)]) }
        let number = await message("gizmos.run", .object(["gizmoID": .string("user.diag"), "inputs": source]))
        XCTAssertEqual(number, "outputs.result: Expected text data but found a number. Operation \"run\" declares result as text; the tool returned 1.")
        platform.promptExecutor = { _ in .init(outputs: ["result": .string(String(repeating: "x", count: 1_048_577))]) }
        let big = await message("gizmos.run", .object(["gizmoID": .string("user.diag"), "inputs": source]))
        XCTAssertTrue(big.hasPrefix("outputs.result: String is 1048577 bytes; the maximum is 1048576. Operation \"run\" declares result as text; the tool returned \"xxxx"), big)
        platform.promptExecutor = { _ in .init(outputs: ["result": .string("ok"), "extra": .string("?")]) }
        let undeclared = await message("gizmos.run", .object(["gizmoID": .string("user.diag"), "inputs": source]))
        XCTAssertEqual(undeclared, "The tool returned an output \"extra\" that operation \"run\" does not declare; its outputs are result.")
    }

    func testScriptThatWritesNoResultFileIsToldWhatToWrite() async throws {
        let uv = ["/opt/homebrew/bin/uv", NSHomeDirectory() + "/.local/bin/uv"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let uv else { throw XCTSkip("uv is required for the Python result test") }
        guard FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/python3") else { throw XCTSkip("Local Python is required for this offline test") }
        var python = manifest()
        python.operations[0].inputs = []
        python.operations[0].execution = .init(runtime: .python, entry: "main.py")
        let draft = try platform.packages.stage(python, files: ["main.py": Data("print('hello from the script')\n".utf8)])
        platform.authorize = { _, _ in true }
        let root = directory!
        let environments = platform.pythonEnvironments
        platform.pythonExecutor = { context in
            try await GizmoPythonExecutor.execute(context, uv: URL(fileURLWithPath: uv), environments: environments, environment: [
                "PATH": "/opt/homebrew/bin:/usr/bin:/bin", "HOME": root.path,
                "UV_CACHE_DIR": root.appendingPathComponent("cache").path,
                "UV_PYTHON": "/opt/homebrew/bin/python3", "UV_PYTHON_DOWNLOADS": "never",
            ])
        }
        do {
            _ = try await platform.run(gizmoID: "user.diag", draftID: draft.id)
            XCTFail("a script that writes no result must fail")
        } catch {
            let text = error.localizedDescription
            XCTAssertTrue(text.hasPrefix("The script exited 0 without writing GIZMO_RESULT_FILE. Write {\"outputs\": {name: value}} to that path."), text)
            XCTAssertTrue(text.contains("hello from the script"), "the logs come along: \(text)")
        }
    }
}
