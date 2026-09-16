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
}
