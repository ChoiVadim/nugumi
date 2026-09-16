import XCTest
@testable import Gizmate

final class GizmoWorkspaceStoreTests: XCTestCase {
    private func directory() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-workspace-\(UUID().uuidString)"))
    }

    @MainActor
    func testRoundTripsTypedWorkspaceAndIncrementsRevision() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GizmoWorkspaceStore(root: root)
        let shortcut = GizmoWorkspaceShortcut(kind: .combo, keyCode: 8, modifiers: 1, keyEquivalent: "c", keyDisplay: "C")
        let override = GizmoWorkspaceOverride(name: "Capture", icon: "camera", instruction: "Capture it")

        let saved = try store.apply(expectedRevision: 0, operations: [
            .setRingSlot(path: [], index: 0, item: .gizmo("user.capture")),
            .setEdge(edge: .left, gizmoIDs: ["user.capture"]),
            .setDismissal(gizmoID: "user.capture", dismissal: .pinned),
            .setShortcut(gizmoID: "user.capture", shortcut: shortcut),
            .setOverride(gizmoID: "user.capture", override: override),
            .setBundledEnabled(gizmoID: "builtin.ask", enabled: false),
        ])

        XCTAssertEqual(saved.revision, 1)
        XCTAssertEqual(saved.ring.slots[0], .gizmo("user.capture"))
        XCTAssertEqual(saved.edges.left, ["user.capture"])
        XCTAssertEqual(saved.edges.dismissalByGizmo["user.capture"], .pinned)
        XCTAssertEqual(saved.shortcuts["user.capture"], shortcut)
        XCTAssertEqual(saved.overrides["user.capture"], override)
        XCTAssertEqual(saved.disabledBundledGizmos, ["builtin.ask"])

        let restarted = GizmoWorkspaceStore(root: root)
        XCTAssertEqual(restarted.snapshot(), saved)
    }

    @MainActor
    func testStaleRevisionDoesNotChangeMemoryOrDisk() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GizmoWorkspaceStore(root: root)
        let first = try store.apply(expectedRevision: 0, operations: [
            .setRingSlot(path: [], index: 0, item: .gizmo("user.first")),
        ])

        XCTAssertThrowsError(try store.apply(expectedRevision: 0, operations: [
            .setRingSlot(path: [], index: 1, item: .gizmo("user.second")),
        ])) { error in
            XCTAssertEqual(error as? GizmoWorkspaceError, .staleRevision(expected: 0, actual: 1))
        }
        XCTAssertEqual(store.snapshot(), first)
        XCTAssertEqual(GizmoWorkspaceStore(root: root).snapshot(), first)
    }

    @MainActor
    func testRejectsDuplicateRingAndEdgePlacements() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GizmoWorkspaceStore(root: root)

        XCTAssertThrowsError(try store.apply(expectedRevision: 0, operations: [
            .setRingSlot(path: [], index: 0, item: .gizmo("user.same")),
            .setRingSlot(path: [], index: 1, item: .gizmo("user.same")),
        ])) { error in
            XCTAssertEqual(error as? GizmoWorkspaceError, .duplicateRingPlacement("user.same"))
        }
        XCTAssertThrowsError(try store.apply(expectedRevision: 0, operations: [
            .setEdge(edge: .left, gizmoIDs: ["user.same"]),
            .setEdge(edge: .right, gizmoIDs: ["user.same"]),
        ])) { error in
            XCTAssertEqual(error as? GizmoWorkspaceError, .duplicateEdgePlacement("user.same"))
        }
        XCTAssertEqual(store.snapshot(), .empty)
    }

    @MainActor
    func testRejectsMultipleTopEdgeResidents() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GizmoWorkspaceStore(root: root)

        XCTAssertThrowsError(try store.apply(expectedRevision: 0, operations: [
            .setEdge(edge: .top, gizmoIDs: ["user.one", "user.two"]),
        ])) { error in
            XCTAssertEqual(error as? GizmoWorkspaceError, .multipleTopEdgeResidents)
        }
        XCTAssertEqual(store.snapshot(), .empty)
    }

    @MainActor
    func testRejectsInvalidFolderLayoutAndDismissalForUndockedGizmo() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GizmoWorkspaceStore(root: root)

        XCTAssertThrowsError(try store.apply(expectedRevision: 0, operations: [
            .setRingSlot(path: [], index: 0, item: .folder("missing")),
        ])) { error in
            XCTAssertEqual(error as? GizmoWorkspaceError, .missingFolder("missing"))
        }
        XCTAssertThrowsError(try store.apply(expectedRevision: 0, operations: [
            .setDismissal(gizmoID: "user.nowhere", dismissal: .pinned),
        ])) { error in
            XCTAssertEqual(error as? GizmoWorkspaceError, .dismissalWithoutEdge("user.nowhere"))
        }
        XCTAssertEqual(store.snapshot(), .empty)
    }

    @MainActor
    func testRingMutationRequiresExactFolderPath() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GizmoWorkspaceStore(root: root)

        XCTAssertThrowsError(try store.apply(expectedRevision: 0, operations: [
            .upsertFolder(.init(id: "child", name: "Child", icon: "circle")),
            .upsertFolder(.init(id: "parent", name: "Parent", icon: "circle", slots: [.folder("child")])),
            .upsertFolder(.init(id: "other", name: "Other", icon: "circle")),
            .setRingSlot(path: [], index: 0, item: .folder("parent")),
            .setRingSlot(path: ["other", "child"], index: 0, item: .gizmo("user.wrong-path")),
        ])) { error in
            XCTAssertEqual(error as? GizmoWorkspaceError, .invalidRingPath(["other", "child"]))
        }
        XCTAssertEqual(store.snapshot(), .empty)
    }

    @MainActor
    func testPersistenceFailurePublishesNothing() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        struct ExpectedFailure: Error {}
        let store = GizmoWorkspaceStore(root: root) { _, _ in throw ExpectedFailure() }

        XCTAssertThrowsError(try store.apply(expectedRevision: 0, operations: [
            .setRingSlot(path: [], index: 0, item: .gizmo("user.unsaved")),
        ]))
        XCTAssertEqual(store.snapshot(), .empty)
        XCTAssertEqual(GizmoWorkspaceStore(root: root).snapshot(), .empty)
    }
}
