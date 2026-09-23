import Foundation
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// The edge tab's badge was removed on 2026-09-23: a tab shows only its
/// icon. A revision is immutable, so one written before still carries the
/// key, and a strict decode would have stranded every gizmo that used it
/// (CLAUDE.md: removing a raw value on disk is a migration).
@MainActor
final class GizmoRetiredBadgeTests: XCTestCase {
    private let oldManifest = """
    {"schemaVersion": 2, "id": "user.instagram", "revision": "1", "name": "Instagram", "origin": "user", "experience": "app",
     "views": [{"id": "chats", "component": "text", "bindings": {"content": {"source": "state", "path": ["count"]}}}],
     "state": {"defaultValue": {"count": 0}},
     "badge": {"source": "state", "path": ["count"]}}
    """

    func testAManifestWrittenWithABadgeStillLoads() throws {
        let manifest = try JSONDecoder().decode(GizmoManifestV2.self, from: Data(oldManifest.utf8))
        XCTAssertEqual(manifest.id, "user.instagram")
        XCTAssertNoThrow(try manifest.validate())
        let written = String(decoding: try JSONEncoder().encode(manifest), as: UTF8.self)
        XCTAssertFalse(written.contains("badge"), "it is read as nothing, and nothing writes it back")
    }

    func testAnUnknownKeyIsStillRefused() {
        let typo = oldManifest.replacingOccurrences(of: "\"badge\"", with: "\"badges\"")
        XCTAssertThrowsError(try JSONDecoder().decode(GizmoManifestV2.self, from: Data(typo.utf8)),
                             "only the retired key is tolerated, not any key")
    }

    func testStagingANewBadgeIsRefusedByName() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = GizmoHostTools(platform: GizmoPlatform(root: directory))
        let manifest = try JSONDecoder().decode(GizmoValueV2.self, from: Data(oldManifest.utf8))
        await XCTAssertThrowsErrorAsync(try await host.handle("gizmos.stage", params: .object([
            "manifest": manifest, "files": .object([:]),
        ]), sessionID: "mcp")) { error in
            XCTAssertTrue(error.localizedDescription.contains("no longer has badge"), error.localizedDescription)
        }
    }
}
