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

    func testAToolOnlyOnAnEdgeIsNotReachableAndAnAppIs() async throws {
        try install("stranger.tool")
        try install("stranger.app", experience: .app)
        _ = await apply([.object(["op": .string("setEdge"), "edge": .string("right"), "gizmoIDs": .array([.string("stranger.tool"), .string("stranger.app")])])])
        let list = try await host.handle("gizmos.list", params: .object([:]), sessionID: "mcp").arrayValue ?? []
        func reachable(_ id: String) -> GizmoValueV2? { list.first { $0["id"] == .string(id) }?["reachable"] }
        XCTAssertEqual(reachable("stranger.tool"), .bool(false))
        XCTAssertEqual(reachable("stranger.app"), .bool(true))

        let workspace = host.library.workspace.snapshot()
        let snapshot = GizmoLibrarySnapshot(items: [try host.library.snapshot(id: "stranger.tool").items[0]], workspace: workspace)
        let response = try GizmoHostTools.libraryResponse(snapshot, isPackage: true)
        XCTAssertEqual(response["next"], .string("stranger.tool is a tool on the right edge and on no ring slot. An edge shows a tool's result when it runs but no tab to start it, so nobody can reach it. Call workspace_inspect, then workspace_apply at its revision with setRingSlot."))

        _ = await apply([slot([], 0, gizmo: "stranger.tool")])
        let after = try await host.handle("gizmos.list", params: .object([:]), sessionID: "mcp").arrayValue ?? []
        XCTAssertEqual(after.first { $0["id"] == .string("stranger.tool") }?["reachable"], .bool(true))
    }

    func testTheGuideAndTheToolDescriptionStateTheContract() throws {
        let guide = GizmoComponentCatalog.authoringGuide
        for sentence in ["the root ring holds 8 slots", "a folder in a root slot holds 16", "a folder inside that folder holds 24",
                         "path is folder ids from the root, never names", "it never inserts or shifts", "top holds one gizmo, left and right any number",
                         "A tool on an edge gets no tab"] {
            XCTAssertTrue(guide.contains(sentence), sentence)
        }
        let apply = try XCTUnwrap(MCPToolCatalog.tools.first { $0.method == "workspace.apply" })
        XCTAssertTrue(apply.description.contains("a folder in a root slot 16"))
        XCTAssertTrue(apply.description.contains("setRingSlot replaces the item at index and never inserts"))
    }
}
