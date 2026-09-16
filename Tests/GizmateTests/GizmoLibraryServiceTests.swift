import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class GizmoLibraryServiceTests: XCTestCase {
    private func directory() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-library-\(UUID().uuidString)"))
    }

    private func manifest(id: String, revision: String, origin: GizmoOriginV2 = .user) -> GizmoManifestV2 {
        .init(id: id, revision: revision, name: id, origin: origin, operations: [
            .init(id: "run", execution: .init(runtime: .prompt, instruction: "Run")),
        ])
    }

    @MainActor
    func testActivationRequiresExactPreviewedDraftAndExpectedActiveRevision() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let packages = GizmoPackageStore(root: root)
        let workspace = GizmoWorkspaceStore(root: root)
        let service = GizmoLibraryService(packages: packages, workspace: workspace)
        let first = try packages.stage(manifest(id: "user.edit", revision: "1"), files: [:])

        XCTAssertThrowsError(try service.activate(.init(
            draftID: first.id, fingerprint: first.fingerprint,
            expectedActiveRevision: nil
        ))) { error in
            XCTAssertEqual(error as? GizmoLibraryError, .previewRequired(first.id))
        }
        try packages.recordPreview(first.id, runID: "preview-1", succeeded: true)
        let activated = try service.activate(.init(
            draftID: first.id, fingerprint: first.fingerprint,
            expectedActiveRevision: nil
        ))
        XCTAssertEqual(activated.items.single?.activeRevision, "1")

        let second = try packages.stage(manifest(id: "user.edit", revision: "2"), files: [:])
        try packages.recordPreview(second.id, runID: "preview-2", succeeded: true)
        XCTAssertThrowsError(try service.activate(.init(
            draftID: second.id, fingerprint: second.fingerprint,
            expectedActiveRevision: "stale"
        ))) { error in
            XCTAssertEqual(error as? GizmoLibraryError, .staleActiveRevision(expected: "stale", actual: "1"))
        }
        XCTAssertThrowsError(try service.activate(.init(
            draftID: second.id, fingerprint: "wrong",
            expectedActiveRevision: "1"
        ))) { error in
            XCTAssertEqual(error as? GizmoLibraryError, .draftFingerprintMismatch(second.id))
        }
        XCTAssertEqual(try packages.package("user.edit").manifest.revision, "1")
    }

    @MainActor
    func testActivationCannotChangeInstalledProvenance() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let packages = GizmoPackageStore(root: root)
        let service = GizmoLibraryService(packages: packages, workspace: GizmoWorkspaceStore(root: root))
        let bundled = try packages.stage(manifest(id: "builtin.explain", revision: "1", origin: .bundled), files: [:])
        _ = try packages.save(bundled.id)
        let forged = try packages.stage(manifest(id: "builtin.explain", revision: "2", origin: .user), files: [:])
        try packages.recordPreview(forged.id, runID: "preview", succeeded: true)

        XCTAssertThrowsError(try service.activate(.init(
            draftID: forged.id,
            fingerprint: forged.fingerprint,
            expectedActiveRevision: "1"
        ))) { error in
            XCTAssertEqual(error as? GizmoLibraryError, .provenanceMismatch)
        }
        XCTAssertEqual(try packages.package("builtin.explain").manifest.origin, .bundled)
        XCTAssertEqual(try packages.package("builtin.explain").manifest.revision, "1")
    }

    @MainActor
    func testBundledDeleteDisablesCleansPlacementAndRestoreKeepsPackage() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let packages = GizmoPackageStore(root: root)
        let workspace = GizmoWorkspaceStore(root: root)
        let service = GizmoLibraryService(packages: packages, workspace: workspace)
        let draft = try packages.stage(manifest(id: "builtin.ask", revision: "1", origin: .bundled), files: [:])
        _ = try packages.save(draft.id)
        _ = try workspace.apply(expectedRevision: 0, operations: [
            .setRingSlot(path: [], index: 0, item: .gizmo("builtin.ask")),
            .setEdge(edge: .top, gizmoIDs: ["builtin.ask"]),
            .setDismissal(gizmoID: "builtin.ask", dismissal: .autoHide),
            .setShortcut(gizmoID: "builtin.ask", shortcut: .init(kind: .combo, keyCode: 1, modifiers: 1)),
        ])

        let deleted = try service.delete(.init(
            gizmoID: "builtin.ask", expectedActiveRevision: "1", expectedWorkspaceRevision: 1
        ))
        XCTAssertFalse(try XCTUnwrap(deleted.items.single).enabled)
        XCTAssertNotNil(try packages.package("builtin.ask"))
        XCTAssertEqual(deleted.workspace.ring.slots[0], .empty)
        XCTAssertTrue(deleted.workspace.edges.top.isEmpty)
        XCTAssertNil(deleted.workspace.edges.dismissalByGizmo["builtin.ask"])
        XCTAssertNil(deleted.workspace.shortcuts["builtin.ask"])

        let restored = try service.restore(.init(
            gizmoID: "builtin.ask", revision: nil, expectedWorkspaceRevision: deleted.workspace.revision
        ))
        XCTAssertTrue(try XCTUnwrap(restored.items.single).enabled)
        XCTAssertEqual(try packages.package("builtin.ask").manifest.revision, "1")
    }

    @MainActor
    func testUserDeleteRetainsRevisionsAndCanRestoreSelectedRevision() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let packages = GizmoPackageStore(root: root)
        let workspace = GizmoWorkspaceStore(root: root)
        let service = GizmoLibraryService(packages: packages, workspace: workspace)
        let one = try packages.stage(manifest(id: "user.keep", revision: "1"), files: [:])
        _ = try packages.save(one.id)
        let two = try packages.stage(manifest(id: "user.keep", revision: "2"), files: [:])
        _ = try packages.save(two.id)

        _ = try service.delete(.init(
            gizmoID: "user.keep", expectedActiveRevision: "2", expectedWorkspaceRevision: 0
        ))
        XCTAssertThrowsError(try packages.package("user.keep"))
        XCTAssertEqual(try packages.package("user.keep", revision: "1").manifest.revision, "1")
        XCTAssertEqual(try packages.package("user.keep", revision: "2").manifest.revision, "2")

        let restored = try service.restore(.init(
            gizmoID: "user.keep", revision: "1", expectedWorkspaceRevision: 1
        ))
        XCTAssertEqual(restored.items.single?.activeRevision, "1")
        XCTAssertEqual(try packages.package("user.keep").manifest.revision, "1")
    }

    @MainActor
    func testWorkspaceFailureRollsBackDeletedUserPointer() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let packages = GizmoPackageStore(root: root)
        let draft = try packages.stage(manifest(id: "user.rollback", revision: "1"), files: [:])
        _ = try packages.save(draft.id)
        struct ExpectedFailure: Error {}
        let workspace = GizmoWorkspaceStore(root: root) { _, _ in throw ExpectedFailure() }
        let service = GizmoLibraryService(packages: packages, workspace: workspace)

        XCTAssertThrowsError(try service.delete(.init(
            gizmoID: "user.rollback", expectedActiveRevision: "1", expectedWorkspaceRevision: 0
        )))
        XCTAssertEqual(try packages.package("user.rollback").manifest.revision, "1")
        XCTAssertEqual(workspace.snapshot(), .empty)
    }

    @MainActor
    func testOpenResolvesEnabledActivePackage() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let packages = GizmoPackageStore(root: root)
        let draft = try packages.stage(manifest(id: "user.open", revision: "1"), files: [:])
        _ = try packages.save(draft.id)
        var opened: String?
        let service = GizmoLibraryService(
            packages: packages,
            workspace: GizmoWorkspaceStore(root: root),
            opener: { opened = $0.manifest.id }
        )

        try service.open(.init(gizmoID: "user.open"))
        XCTAssertEqual(opened, "user.open")
    }
}

private extension Array {
    var single: Element? { count == 1 ? first : nil }
}
