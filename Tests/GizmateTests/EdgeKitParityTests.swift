import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// DESIGN.md §21: the Surface renderer is the kit seen from the manifest
/// side. Two named sets, typed independently on each side, so narrowing or
/// widening either one alone fails here: a component `components_list`
/// offers that nothing draws, or a renderer nothing can declare.
@MainActor
final class EdgeKitParityTests: XCTestCase {
    func testEveryCatalogComponentHasARendererAndEveryRendererACatalogEntry() {
        let catalog = Set(GizmoComponentCatalog.components.map(\.id))
        let rendered = Set(KitComponent.allCases.map(\.rawValue))
        XCTAssertFalse(catalog.isEmpty)
        XCTAssertEqual(catalog.subtracting(rendered), [], "components_list offers these and the renderer draws \"needs a newer Gizmate\" for them")
        XCTAssertEqual(rendered.subtracting(catalog), [], "the renderer draws these and no manifest can declare them")
        // The fixture discriminates: one stray id on either side breaks it.
        XCTAssertNotEqual(catalog.union(["kit.stray"]), rendered)
        XCTAssertNotEqual(catalog, rendered.union(["kit.stray"]))
    }

    /// The rule travels with the server: an agent reads it in the initialize
    /// text and again in components_list, and it says the same thing in both.
    func testComponentsListAndInitializeCarryTheKitRule() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("edge-kit-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = GizmoHostTools(platform: GizmoPlatform(root: directory))
        let listed = try await host.handle("components.list", params: .object([:]), sessionID: MCPSession.sessionID)
        XCTAssertEqual(listed["kit"], .string(GizmoComponentCatalog.kitRule))
        XCTAssertTrue(MCPInstructions.text.contains(GizmoComponentCatalog.kitRule))
        XCTAssertTrue(GizmoComponentCatalog.kitRule.contains("whole vocabulary"))
        XCTAssertTrue(GizmoComponentCatalog.kitRule.contains("no styling"))
        // Each component says what it is for, and which config keys it takes.
        for component in try XCTUnwrap(listed["components"]?.arrayValue) {
            XCTAssertFalse(component["summary"]?.stringValue?.isEmpty ?? true)
            XCTAssertNotNil(component["config"]?.objectValue, "\(component["id"]?.stringValue ?? "?") lists its config keys, even when there are none")
        }
    }
}
