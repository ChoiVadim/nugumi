import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 3 F6/F7: the ring's capacities, what path means, whether
/// setRingSlot inserts, and what an edge takes were all guesses, and a full
/// folder answered "The Ring slot index is invalid."
@MainActor
final class GizmoPlacementContractTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-placement-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory)
        host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func install(_ id: String, experience: GizmoExperienceV2 = .tool) throws {
        let manifest = GizmoManifestV2(id: id, revision: "1", name: id, origin: .user, experience: experience,
            operations: [.init(id: "run", outputs: [.init(name: "result", type: .text)], execution: .init(runtime: .prompt, instruction: "Hi"))],
            views: experience == .app ? [.init(id: "v", component: "text")] : [])
        _ = try platform.packages.save(try platform.packages.stage(manifest, files: [:]).id)
    }

    private func apply(_ operations: [GizmoValueV2]) async -> String {
        let revision = host.library.workspace.snapshot().revision
        do {
            _ = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(Double(revision)), "operations": .array(operations)]), sessionID: "mcp")
            return "applied"
        } catch { return MCPSession.errorText(error) }
    }

    private func slot(_ path: [String], _ index: Int, gizmo id: String) -> GizmoValueV2 {
        .object(["op": .string("setRingSlot"), "path": .array(path.map(GizmoValueV2.string)), "index": .number(Double(index)),
                 "item": .object(["kind": .string("gizmo"), "id": .string(id)])])
    }

    func testAFullRingAndAFullFolderSayTheirSizeWhatIsFreeAndHowToGrow() async throws {
        for index in 0..<17 { try install("stranger.g\(index)") }
        let root = await apply([slot([], 8, gizmo: "stranger.g0")])
        XCTAssertEqual(root, "The root ring holds 8 slots, index 0 to 7, so index 8 is past its end. Empty now: 0, 1, 2, 3, 4, 5, 6, 7. setRingSlot replaces the item at an index below 8. For more room, upsertFolder a new folder {id, name, icon, slots} and setRingSlot {\"kind\": \"folder\", \"id\": <its id>} into a slot at path []; a folder there holds 16.")

        let slots = (0..<16).map { GizmoValueV2.object(["kind": .string("gizmo"), "id": .string("stranger.g\($0)")]) }
        let made = await apply([
            .object(["op": .string("upsertFolder"), "folder": .object(["id": .string("more"), "name": .string("More"), "icon": .string("folder"), "slots": .array(slots)])]),
            .object(["op": .string("setRingSlot"), "path": .array([]), "index": .number(7), "item": .object(["kind": .string("folder"), "id": .string("more")])]),
        ])
        XCTAssertEqual(made, "applied")
        let full = await apply([slot(["more"], 16, gizmo: "stranger.g16")])
        XCTAssertEqual(full, "Folder \"More\" (id \"more\") holds 16 slots, index 0 to 15, so index 16 is past its end. All 16 are taken. setRingSlot replaces the item at an index below 16. For more room, upsertFolder a new folder {id, name, icon, slots} and setRingSlot {\"kind\": \"folder\", \"id\": <its id>} into a slot at path [\"more\"]; a folder there holds 24.")
    }

    func testAPathByNameListsTheFolderIDsItCouldHaveUsed() async throws {
        try install("stranger.one")
        _ = await apply([
            .object(["op": .string("upsertFolder"), "folder": .object(["id": .string("6D6F-0001"), "name": .string("More"), "icon": .string("folder"), "slots": .array([])])]),
            .object(["op": .string("setRingSlot"), "path": .array([]), "index": .number(3), "item": .object(["kind": .string("folder"), "id": .string("6D6F-0001")])]),
        ])
        let byName = await apply([slot(["More"], 0, gizmo: "stranger.one")])
        XCTAssertEqual(byName, "path [\"More\"] does not lead to a folder: the root ring has no folder slot with id \"More\", and its folders are \"More\" (id \"6D6F-0001\"). path is folder ids from the root, never names.")
        let tooDeep = await apply([slot(["a", "b", "c"], 0, gizmo: "stranger.one")])
        XCTAssertEqual(tooDeep, "path [\"a\", \"b\", \"c\"] is 3 folders deep, and folders nest two deep: path is [] for the root ring, [folderID] for a folder in a root slot, or [folderID, childID] for a folder inside it.")
    }

    private func folder(_ id: String, _ name: String, slots: [GizmoValueV2]) -> GizmoValueV2 {
        .object(["op": .string("upsertFolder"), "folder": .object(["id": .string(id), "name": .string(name), "icon": .string("folder"), "slots": .array(slots)])])
    }

    private func item(_ kind: String, _ id: String) -> GizmoValueV2 {
        .object(["kind": .string(kind), "id": .string(id)])
    }

    /// tester1 round 8 N10: the error for ["r8-tools"] listed only the root's
    /// folders, and the nested one's path had to be worked out by hand.
    func testAWrongPathToANestedFolderSaysWhereItIsAndListsEveryFolderByPath() async throws {
        try install("stranger.one")
        _ = await apply([
            folder("r8", "Round 8", slots: []),
            folder("more", "More", slots: [item("folder", "r8")]),
            .object(["op": .string("setRingSlot"), "path": .array([]), "index": .number(5), "item": item("folder", "more")]),
        ])
        let refused = await apply([slot(["r8"], 0, gizmo: "stranger.one")])
        XCTAssertEqual(refused, "path [\"r8\"] does not lead to a folder: the root ring has no folder slot with id \"r8\", and its folders are \"More\" (id \"more\"). \"r8\" is at path [\"more\", \"r8\"]. Every folder by its path: [\"more\"] \"More\", [\"more\", \"r8\"] \"Round 8\". path is folder ids from the root, never names.")
        let placed = await apply([slot(["more", "r8"], 0, gizmo: "stranger.one")])
        XCTAssertEqual(placed, "applied", "the path the error named works")
    }

    /// tester1 round 8 N9: removeFolder with six gizmos inside said nothing
    /// about them.
    func testRemovingAFolderNamesTheGizmosItLeftNowhere() async throws {
        for id in ["stranger.a", "stranger.b", "stranger.kept"] { try install(id) }
        let made = await apply([
            folder("r8", "Round 8", slots: [item("gizmo", "stranger.a"), .object(["kind": .string("empty")]), item("gizmo", "stranger.b")]),
            folder("more", "More", slots: [item("folder", "r8"), item("gizmo", "stranger.kept")]),
            .object(["op": .string("setRingSlot"), "path": .array([]), "index": .number(0), "item": item("folder", "more")]),
        ])
        XCTAssertEqual(made, "applied")
        let revision = host.library.workspace.snapshot().revision
        let reply = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(Double(revision)),
            "operations": .array([.object(["op": .string("removeFolder"), "id": .string("r8")])])]), sessionID: "mcp")
        let unplaced = try XCTUnwrap(reply["unplaced"]?.arrayValue)
        XCTAssertEqual(unplaced.map { $0["gizmoID"] }, [.string("stranger.a"), .string("stranger.b")], "kept, beside the folder, is still reachable")
        XCTAssertEqual(unplaced.first?["path"], .array([.string("more"), .string("r8")]))
        XCTAssertEqual(unplaced.last?["index"], .number(2))
        XCTAssertEqual(unplaced.first?["next"], .string("stranger.a was at slot 0 of folder \"Round 8\" (path [\"more\", \"r8\"]), which this apply removed. It is on no ring slot and no edge now, so nobody can reach it; setRingSlot puts it in any free slot."))
    }

    func testTheGuideSaysAnAppNeedsAView() {
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("An app needs at least one view, and staging refuses one without"))
    }

    func testSetRingSlotReplacesAndAFolderCannotHoldMoreThanItsOrbit() async throws {
        try install("stranger.a")
        try install("stranger.b")
        _ = await apply([slot([], 2, gizmo: "stranger.a")])
        _ = await apply([slot([], 2, gizmo: "stranger.b")])
        let ring = host.library.workspace.snapshot().ring.slots
        XCTAssertEqual(ring, [.empty, .empty, .gizmo("stranger.b")], "index 2 replaced, earlier slots padded, nothing shifted")

        let oversized = (0..<17).map { _ in GizmoValueV2.object(["kind": .string("empty")]) } + [.object(["kind": .string("gizmo"), "id": .string("stranger.a")])]
        let refused = await apply([
            .object(["op": .string("upsertFolder"), "folder": .object(["id": .string("big"), "name": .string("Big"), "icon": .string("folder"), "slots": .array(oversized)])]),
            .object(["op": .string("setRingSlot"), "path": .array([]), "index": .number(5), "item": .object(["kind": .string("folder"), "id": .string("big")])]),
        ])
        XCTAssertEqual(refused, "Folder \"Big\" (id \"big\") holds 16 slots here, and its slots put an item at index 17. Move the rest into a folder inside it: upsertFolder a new folder, and make one of these slots {\"kind\": \"folder\", \"id\": <its id>}.")
    }

    // tester2: three tools sat in the edge arrays, the dock drew none of them,
    // and the agent believed them placed. An edge takes apps only.
    func testAToolIsRefusedOnAnEdgeWithTheRingAsTheFix() async throws {
        try install("stranger.tool")
        try install("stranger.app", experience: .app)
        let refused = await apply([.object(["op": .string("setEdge"), "edge": .string("right"), "gizmoIDs": .array([.string("stranger.app"), .string("stranger.tool")])])])
        XCTAssertEqual(refused, "setEdge right: stranger.tool is a tool, and an edge draws only apps (experience app), so it would be listed there and shown nowhere. Leave it out of gizmoIDs and put it on the ring: setRingSlot {\"kind\": \"gizmo\", \"id\": \"stranger.tool\"} at a free root index, or at path [folderID] in a folder.")
        XCTAssertEqual(host.library.workspace.snapshot().edges.right, [], "the batch changed nothing")
        let accepted = await apply([.object(["op": .string("setEdge"), "edge": .string("right"), "gizmoIDs": .array([.string("stranger.app")])])])
        XCTAssertEqual(accepted, "applied")
    }

    func testAToolLeftOnAnEdgeIsReportedUnrenderableAndUnreachable() async throws {
        try install("stranger.tool")
        try install("stranger.app", experience: .app)
        // Written before the rule, straight into the store the way tester2's were.
        let store = host.library.workspace
        _ = try store.apply(expectedRevision: store.snapshot().revision, operations: [.setEdge(edge: .left, gizmoIDs: ["stranger.tool", "stranger.app"])])

        let inspected = try await host.handle("workspace.inspect", params: .object([:]), sessionID: "mcp")
        XCTAssertEqual(inspected["unrenderable"], .array([.object([
            "gizmoID": .string("stranger.tool"), "edge": .string("left"),
            "reason": .string("stranger.tool is a tool, and an edge draws only apps, so the left edge lists it and shows nothing. Call workspace_apply with setEdge left leaving it out, and setRingSlot {\"kind\": \"gizmo\", \"id\": \"stranger.tool\"} at a free index of the ring or a folder."),
        ])]))
        let list = try await host.handle("gizmos.list", params: .object([:]), sessionID: "mcp")["gizmos"]?.arrayValue ?? []
        XCTAssertEqual(list.first { $0["id"] == .string("stranger.tool") }?["reachable"], .bool(false))
        XCTAssertEqual(list.first { $0["id"] == .string("stranger.app") }?["reachable"], .bool(true))

        // Following the reason clears the report.
        let revision = store.snapshot().revision
        let moved = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(Double(revision)), "operations": .array([
            .object(["op": .string("setEdge"), "edge": .string("left"), "gizmoIDs": .array([.string("stranger.app")])]),
            .object(["op": .string("setRingSlot"), "path": .array([]), "index": .number(0), "item": .object(["kind": .string("gizmo"), "id": .string("stranger.tool")])]),
        ])]), sessionID: "mcp")
        XCTAssertNil(moved["unrenderable"])
        let after = try await host.handle("workspace.inspect", params: .object([:]), sessionID: "mcp")
        XCTAssertNil(after["unrenderable"])
    }

    func testRestoringADeletedToolDoesNotPutItBackOnItsEdge() async throws {
        try install("stranger.tool")
        let store = host.library.workspace
        _ = try store.apply(expectedRevision: 0, operations: [
            .setRingSlot(path: [], index: 1, item: .gizmo("stranger.tool")),
            .setEdge(edge: .right, gizmoIDs: ["stranger.tool"]),
            .setDismissal(gizmoID: "stranger.tool", dismissal: .pinned),
        ])
        _ = try await host.handle("gizmos.delete", params: .object(["gizmoID": .string("stranger.tool"), "expectedActiveRevision": .string("1"), "expectedWorkspaceRevision": .number(1)]), sessionID: "mcp")
        let restored = try await host.handle("gizmos.restore", params: .object(["gizmoID": .string("stranger.tool"), "revision": .string("1"), "expectedWorkspaceRevision": .number(2)]), sessionID: "mcp")
        let workspace = try XCTUnwrap(restored["workspace"]).decode(GizmoWorkspaceV1.self)
        XCTAssertEqual(workspace.ring.slots[1], .gizmo("stranger.tool"))
        XCTAssertEqual(workspace.edges.right, [])
        XCTAssertNil(workspace.edges.dismissalByGizmo["stranger.tool"])
        XCTAssertEqual(restored["reachable"], .bool(true))
    }

    /// The stranger eval's cleanup, 2026-09-16: gizmos_delete failed for a
    /// gizmo in a folder inside More ("path [\"r8-tools\"] does not lead to a
    /// folder"), because its placement was cleared at [folderID].
    func testDeletingAGizmoInANestedFolderClearsItAndRestorePutsItBack() async throws {
        try install("stranger.nested")
        try install("stranger.stray")
        let store = host.library.workspace
        _ = try store.apply(expectedRevision: 0, operations: [
            .upsertFolder(.init(id: "r8", name: "Round 8", icon: "folder", slots: [.empty, .gizmo("stranger.nested")])),
            .upsertFolder(.init(id: "more", name: "More", icon: "folder", slots: [.folder("r8")])),
            .setRingSlot(path: [], index: 2, item: .folder("more")),
            // A folder no slot shows, still holding a gizmo.
            .upsertFolder(.init(id: "orphan", name: "Orphan", icon: "folder", slots: [.gizmo("stranger.stray")])),
        ])
        _ = try await host.handle("gizmos.delete", params: .object(["gizmoID": .string("stranger.nested"), "expectedActiveRevision": .string("1"), "expectedWorkspaceRevision": .number(1)]), sessionID: "mcp")
        XCTAssertEqual(store.snapshot().ring.folders.first { $0.id == "r8" }?.slots, [.empty, .empty])
        _ = try await host.handle("gizmos.delete", params: .object(["gizmoID": .string("stranger.stray"), "expectedActiveRevision": .string("1"), "expectedWorkspaceRevision": .number(Double(store.snapshot().revision))]), sessionID: "mcp")
        XCTAssertEqual(store.snapshot().ring.folders.first { $0.id == "orphan" }?.slots, [.empty])

        _ = try await host.handle("gizmos.restore", params: .object(["gizmoID": .string("stranger.nested"), "revision": .string("1"), "expectedWorkspaceRevision": .number(Double(store.snapshot().revision))]), sessionID: "mcp")
        XCTAssertEqual(store.snapshot().ring.folders.first { $0.id == "r8" }?.slots, [.empty, .gizmo("stranger.nested")], "back in its nested slot")
    }

    func testTheGuideAndTheToolDescriptionStateTheContract() throws {
        let guide = GizmoComponentCatalog.authoringGuide
        for sentence in ["the root ring holds 8 slots", "a folder in a root slot holds 16", "a folder inside that folder holds 24",
                         "path is folder ids from the root, never names", "it never inserts or shifts", "top holds one gizmo, left and right any number",
                         "An edge takes apps only", "setEdge with a tool is refused"] {
            XCTAssertTrue(guide.contains(sentence), sentence)
        }
        let apply = try XCTUnwrap(MCPToolCatalog.tools.first { $0.method == "workspace.apply" })
        XCTAssertTrue(apply.description.contains("a folder in a root slot 16"))
        XCTAssertTrue(apply.description.contains("setRingSlot replaces the item at index and never inserts"))
        XCTAssertTrue(apply.description.contains("setEdge with a tool is refused"))
        XCTAssertTrue(try XCTUnwrap(MCPToolCatalog.tools.first { $0.method == "workspace.inspect" }).description.contains("unrenderable"))
    }
}
