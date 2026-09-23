import Foundation
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// A gizmo that is a service may wear its own mark on the edge tab: the
/// Instagram tab asked for on 2026-09-23 was a pair of speech bubbles.
@MainActor
final class GizmoIconFileTests: XCTestCase {
    private let svg = ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect width="10" height="10" fill="#E1306C"/></svg>"##

    private func manifest(icon: String) -> GizmoValueV2 {
        .object(["schemaVersion": .number(2), "id": .string("user.mark"), "revision": .string("1"), "name": .string("Mark"),
                 "origin": .string("user"), "icon": .string(icon),
                 "operations": .array([.object(["id": .string("run"), "execution": .object(["runtime": .string("prompt"), "instruction": .string("x")])])])])
    }

    func testAnIconNamesAPackageFileOrASymbol() throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data(svg.utf8).write(to: directory.appendingPathComponent("icon.svg"))

        let icon = RingIconKind.gizmo("icon.svg", packageDirectory: directory)
        XCTAssertEqual(icon, .file(directory.appendingPathComponent("icon.svg")))
        XCTAssertFalse(icon.isTemplate, "a mark keeps its colours")
        XCTAssertGreaterThan(icon.image(pointSize: 15).size.width, 0)
        XCTAssertEqual(RingIconKind.gizmo("doc.on.clipboard", packageDirectory: directory), .symbol("doc.on.clipboard"),
                       "a symbol name has dots and is still a symbol")
        XCTAssertEqual(RingIconKind.gizmo("missing.svg", packageDirectory: directory), .symbol("missing.svg"))
        XCTAssertTrue(RingIconKind.symbol("x").isTemplate)
    }

    func testStagingChecksTheIconFile() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = GizmoHostTools(platform: GizmoPlatform(root: directory))
        let staged = try await host.handle("gizmos.stage", params: .object([
            "manifest": manifest(icon: "icon.svg"), "files": .object(["icon.svg": .string(svg)]),
        ]), sessionID: "mcp")
        XCTAssertNotNil(staged["draftID"])
        await XCTAssertThrowsErrorAsync(try await host.handle("gizmos.stage", params: .object([
            "manifest": manifest(icon: "icon.svg"), "files": .object([:]),
        ]), sessionID: "mcp")) { error in
            XCTAssertTrue(error.localizedDescription.contains("not among the package files"), error.localizedDescription)
        }
        await XCTAssertThrowsErrorAsync(try await host.handle("gizmos.stage", params: .object([
            "manifest": manifest(icon: "logo.png"), "files": .object([:]),
        ]), sessionID: "mcp")) { error in
            XCTAssertTrue(error.localizedDescription.contains("an icon file is an .svg"), error.localizedDescription)
        }
    }
}
