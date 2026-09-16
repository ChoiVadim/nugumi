import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 5, N7: a resident an agent opens with gizmos_open to look
/// at it stays open on the person's screen, refreshing, until the person
/// dismisses it. gizmos_close is the counterpart, named the way the pair
/// convention reads.
@MainActor
final class GizmoCloseTests: XCTestCase {
    func testGizmosCloseHandsTheIDToTheAppsCloser() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-close-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var opened: [String] = [], closed: [String] = []
        let library = GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory),
                                          opener: { opened.append($0.manifest.id) }, closer: { closed.append($0) })
        let host = GizmoHostTools(platform: platform, library: library)
        let manifest = GizmoManifestV2(id: "user.shelf", revision: "1", name: "Shelf", origin: .user, experience: .app,
            operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Run"))], views: [.init(id: "v", component: "text")])
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)

        _ = try await host.handle("gizmos.open", params: .object(["gizmoID": .string("user.shelf")]), sessionID: MCPSession.sessionID)
        let reply = try await host.handle("gizmos.close", params: .object(["gizmoID": .string("user.shelf")]), sessionID: MCPSession.sessionID)
        XCTAssertEqual(reply, .object(["closed": .bool(true)]))
        XCTAssertEqual(opened, ["user.shelf"])
        XCTAssertEqual(closed, ["user.shelf"])
    }

    func testTheGuideNamesThePair() {
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("gizmos_close"), "the workflow line says what closes what gizmos_open opened")
        let tool = MCPToolCatalog.tools.first { $0.name == "gizmos_close" }
        XCTAssertNotNil(tool)
        XCTAssertEqual(tool?.wire["annotations"]?["destructiveHint"]?.boolValue, false)
    }
}
