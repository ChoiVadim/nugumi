import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 3 F9 and round 5 N4: a draft's previews kept state, but
/// state_read refused the draft ("No gizmo … exists") and ignored draftID,
/// so an agent could not see what its list would show before activating.
@MainActor
final class GizmoDraftStateTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-draft-state-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory)
        host = GizmoHostTools(platform: platform)
        platform.pythonExecutor = { context in
            let count = context.state?.value["count"]?.numberValue ?? 0
            return .init(outputs: [:], state: .object(["count": .number(count + 1)]))
        }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private let tally = GizmoManifestV2(id: "stranger.tally", revision: "1", name: "Tally", origin: .user, experience: .app,
        operations: [.init(id: "increment", execution: .init(runtime: .python, entry: "main.py"))],
        views: [.init(id: "count", component: "text", bindings: ["content": .init(source: .state, path: ["count"])])],
        state: .init(defaultValue: .object(["count": .number(0)])))

    private func call(_ method: String, _ params: [String: GizmoValueV2]) async throws -> GizmoValueV2 {
        try await host.handle(method, params: .object(params), sessionID: "mcp")
    }

    private func message(_ method: String, _ params: [String: GizmoValueV2]) async -> String {
        do { _ = try await call(method, params); return "no error" } catch { return MCPSession.errorText(error) }
    }

    func testADraftsPreviewStateReadsWithItsDraftID() async throws {
        let staged = try await call("gizmos.stage", ["manifest": try .init(encoding: tally), "files": .object(["main.py": .string("")])])
        let draftID = try XCTUnwrap(staged["draftID"])

        let before = try await call("state.read", ["gizmoID": .string(tally.id), "draftID": draftID])
        XCTAssertEqual(before["revision"], .number(0))
        XCTAssertEqual(before["value"], .object(["count": .number(0)]), "the default until the first preview")

        for _ in 0..<2 { _ = try await call("gizmos.run", ["gizmoID": .string(tally.id), "draftID": draftID]) }
        let after = try await call("state.read", ["gizmoID": .string(tally.id), "draftID": draftID])
        XCTAssertEqual(after["revision"], .number(2))
        XCTAssertEqual(after["value"], .object(["count": .number(2)]))

        // An agent can seed the preview, and the next preview starts from it.
        _ = try await call("state.update", ["gizmoID": .string(tally.id), "draftID": draftID, "expectedRevision": .number(2), "value": .object(["count": .number(40)])])
        _ = try await call("gizmos.run", ["gizmoID": .string(tally.id), "draftID": draftID])
        let seeded = try await call("state.read", ["gizmoID": .string(tally.id), "draftID": draftID])
        XCTAssertEqual(seeded["value"], .object(["count": .number(41)]))
    }

    func testWithoutDraftIDTheErrorNamesTheDraftToPass() async throws {
        let staged = try await call("gizmos.stage", ["manifest": try .init(encoding: tally), "files": .object(["main.py": .string("")])])
        let draftID = try XCTUnwrap(staged["draftID"]?.stringValue)
        let refused = await message("state.read", ["gizmoID": .string(tally.id)])
        XCTAssertEqual(refused, "stranger.tally is not installed; it is staged as draft \(draftID). A draft's state is what its previews keep: call state_read again with draftID \"\(draftID)\". Before the first preview it is revision 0 with the default value.")
        let other = await message("state.read", ["gizmoID": .string("stranger.other"), "draftID": .string(draftID)])
        XCTAssertEqual(other, "Draft \(draftID) belongs to stranger.tally. Call state_read again with gizmoID stranger.tally.")
        let never = await message("state.read", ["gizmoID": .string("stranger.never")])
        XCTAssertEqual(never, "No gizmo stranger.never exists. gizmos_list names the installed ones.")
    }

    /// tester1 round 7 N6: after a delete, state_read pointed at a draft
    /// superseded before activation, while gizmos_inspect said deleted.
    func testADeletedGizmoSaysSoAndNamesTheRevisionToRestore() async throws {
        let staged = try await call("gizmos.stage", ["manifest": try .init(encoding: tally), "files": .object(["main.py": .string("")])])
        _ = try await call("gizmos.run", ["gizmoID": .string(tally.id), "draftID": try XCTUnwrap(staged["draftID"])])
        let activated = try await call("gizmos.activate", ["draftID": try XCTUnwrap(staged["draftID"]), "fingerprint": try XCTUnwrap(staged["fingerprint"])])
        _ = try await call("gizmos.run", ["gizmoID": .string(tally.id)])
        // A later draft of the same id, never activated: the one the old message named.
        _ = try await call("gizmos.stage", ["manifest": try .init(encoding: tally), "files": .object(["main.py": .string("# v2")])])
        let workspace = try XCTUnwrap(activated["workspace"]?["revision"])
        _ = try await call("gizmos.delete", ["gizmoID": .string(tally.id), "expectedActiveRevision": .string("1"), "expectedWorkspaceRevision": workspace])

        let refused = await message("state.read", ["gizmoID": .string(tally.id)])
        XCTAssertEqual(refused, "stranger.tally was deleted. gizmos_restore with revision \"1\" (retained: \"1\"), at the revision workspace_inspect returns, brings it back with its state; then call state_read again.")

        let current = try await call("workspace.inspect", [:])
        _ = try await call("gizmos.restore", ["gizmoID": .string(tally.id), "revision": .string("1"), "expectedWorkspaceRevision": try XCTUnwrap(current["revision"])])
        let restored = try await call("state.read", ["gizmoID": .string(tally.id)])
        XCTAssertEqual(restored["value"], .object(["count": .number(1)]), "the restore brings the state back, as the message says")
    }

    func testTheInstalledInstanceIsNotTheDraftsPreview() async throws {
        let staged = try await call("gizmos.stage", ["manifest": try .init(encoding: tally), "files": .object(["main.py": .string("")])])
        let draftID = try XCTUnwrap(staged["draftID"])
        _ = try await call("gizmos.run", ["gizmoID": .string(tally.id), "draftID": draftID])
        _ = try await call("gizmos.activate", ["draftID": draftID, "fingerprint": try XCTUnwrap(staged["fingerprint"])])
        let installed = try await call("state.read", ["gizmoID": .string(tally.id)])
        XCTAssertEqual(installed["revision"], .number(0), "installed state starts from the default, as the guide says")
    }
}
