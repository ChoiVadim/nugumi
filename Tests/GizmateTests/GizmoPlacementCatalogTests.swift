import GizmateToolAgentCore
import XCTest
@testable import Gizmate

@MainActor
final class GizmoPlacementCatalogTests: XCTestCase {
    private func manifest(id: String, name: String, experience: GizmoExperienceV2 = .tool) -> GizmoManifestV2 {
        GizmoManifestV2(id: id, revision: "1", name: name, origin: .user, experience: experience,
            operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Run"))])
    }

    func testPublishedReplacementKeepsSlotIdentityAndDoesNotRewriteLegacyTool() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ToolsStore(directoryURL: directory, migrateLegacy: false)
        let original = store.save(GizmateTool(name: "Original", prompt: "Original prompt"))
        let savedFile = store.directory(for: original.id).appendingPathComponent("tool.json")
        let savedBytes = try Data(contentsOf: savedFile)
        let replacement = GizmoPresentation.tool(manifest(
            id: ToolRef.generated(original.id).storageID, name: "Published replacement"))

        let tools = GizmoPlacementCatalog.tools(legacy: store.tools, projected: [replacement])
        XCTAssertEqual(tools.count, 1)
        XCTAssertEqual(tools.first?.id, original.id)
        XCTAssertEqual(tools.first?.name, "Published replacement")
        XCTAssertEqual(try Data(contentsOf: savedFile), savedBytes)
        XCTAssertEqual(store.tool(id: original.id), original)

        var invoked: UUID?
        var dismissed = false
        let slots = RingBuilder.slots(
            configuration: .init(layout: .init(slots: [.empty, .tool(original.id)]), tools: tools),
            handlers: .init(tool: { invoked = $0.id }),
            dismiss: { dismissed = true })
        XCTAssertNil(slots[0])
        let item = try XCTUnwrap(slots[1])
        XCTAssertEqual(item.label, "Published replacement")
        item.handler()
        XCTAssertTrue(dismissed)
        XCTAssertEqual(invoked, original.id)
    }

    func testManifestAppKeepsItsNestedRingSlotWithoutALegacyLayout() throws {
        let app = GizmoPresentation.tool(manifest(id: "user.board", name: "Board", experience: .app))
        XCTAssertNil(app.layout)
        let tools = GizmoPlacementCatalog.tools(legacy: [], projected: [app])
        let folder = RingFolder(name: "Apps", symbolName: "folder", layout: .init(slots: [.empty, .tool(app.id)]))
        var invoked: UUID?
        let slots = RingBuilder.slots(
            configuration: .init(layout: .init(slots: [.folder(folder.id)]), tools: tools, folders: [folder]),
            handlers: .init(tool: { invoked = $0.id }), dismiss: {})
        let nested = try XCTUnwrap(slots[0]).subItems
        XCTAssertNil(nested[0])
        let item = try XCTUnwrap(nested[1])
        XCTAssertEqual(item.label, "Board")
        item.handler()
        XCTAssertEqual(invoked, app.id)
    }

    func testUnfinishedLegacyEntriesRemainEditableBesidePackageProjections() {
        let unfinished = GizmateTool(name: "Unfinished", createdAt: .distantPast)
        let package = GizmoPresentation.tool(manifest(id: "user.saved", name: "Saved"))
        XCTAssertFalse(unfinished.isUsable)
        let tools = GizmoPlacementCatalog.tools(legacy: [unfinished], projected: [package])
        XCTAssertEqual(tools.map(\.id), [unfinished.id, package.id])
    }

    func testRefreshingTransientProjectionDatesDoesNotReorderPackages() {
        var first = GizmoPresentation.tool(manifest(id: "user.first", name: "First"))
        var second = GizmoPresentation.tool(manifest(id: "user.second", name: "Second"))
        first.createdAt = .distantFuture
        second.createdAt = .distantPast
        let tools = GizmoPlacementCatalog.tools(legacy: [], projected: [first, second, first])
        XCTAssertEqual(tools.map(\.id), [first.id, second.id])
    }
}
