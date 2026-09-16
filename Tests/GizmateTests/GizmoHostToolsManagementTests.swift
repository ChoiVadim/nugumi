import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class GizmoHostToolsManagementTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(
            FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-host-management-\(UUID().uuidString)")
        )
    }

    private func manifest(id: String = "user.managed", revision: String = "1") -> GizmoManifestV2 {
        .init(
            id: id,
            revision: revision,
            name: "Managed",
            origin: .user,
            operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Run"))]
        )
    }

    @MainActor
    func testHomeCanInspectAndApplyTypedWorkspaceOperations() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let workspace = GizmoWorkspaceStore(root: directory)
        let host = GizmoHostTools(
            platform: platform,
            library: GizmoLibraryService(packages: platform.packages, workspace: workspace)
        )
        let installed = try platform.packages.stage(manifest(), files: [:])
        _ = try platform.packages.save(installed.id)

        let initial = try await host.handle("workspace.inspect", params: .object([:]), sessionID: "home")
        XCTAssertEqual(initial["revision"], .number(0))

        let applied = try await host.handle(
            "workspace.apply",
            params: .object([
                "expectedRevision": .number(0),
                "operations": .array([
                    .object([
                        "op": .string("setRingSlot"),
                        "path": .array([]),
                        "index": .number(0),
                        "item": .object(["kind": .string("gizmo"), "id": .string("user.managed")]),
                    ]),
                    .object([
                        "op": .string("setEdge"),
                        "edge": .string("left"),
                        "gizmoIDs": .array([.string("user.managed")]),
                    ]),
                    .object([
                        "op": .string("setDismissal"),
                        "gizmoID": .string("user.managed"),
                        "dismissal": .string("pinned"),
                    ]),
                ]),
            ]),
            sessionID: "home"
        )

        XCTAssertEqual(applied["revision"], .number(1))
        XCTAssertEqual(workspace.snapshot().ring.slots.first, .gizmo("user.managed"))
        XCTAssertEqual(workspace.snapshot().edges.left, ["user.managed"])
        XCTAssertEqual(workspace.snapshot().edges.dismissalByGizmo["user.managed"], .pinned)
    }

    /// External agents over MCP share one session and manage the library the
    /// way Home does; the gate is a named set so a third such session is a
    /// one-line, reviewed change rather than a string comparison nobody finds.
    @MainActor
    func testMCPSessionManagesLibraryAndWorkspace() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let workspace = GizmoWorkspaceStore(root: directory)
        let host = GizmoHostTools(
            platform: platform,
            library: GizmoLibraryService(packages: platform.packages, workspace: workspace)
        )
        let installed = try platform.packages.stage(manifest(), files: [:])
        _ = try platform.packages.save(installed.id)

        let applied = try await host.handle(
            "workspace.apply",
            params: .object([
                "expectedRevision": .number(0),
                "operations": .array([
                    .object([
                        "op": .string("setEdge"),
                        "edge": .string("right"),
                        "gizmoIDs": .array([.string("user.managed")]),
                    ]),
                ]),
            ]),
            sessionID: "mcp"
        )

        XCTAssertEqual(applied["revision"], .number(1))
        XCTAssertEqual(workspace.snapshot().edges.right, ["user.managed"])
        XCTAssertEqual(GizmoHostTools.libraryManagementSessions, ["home", "mcp"])
    }

    @MainActor
    func testSavedAgentCannotMutateLibraryOrWorkspace() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform)

        do {
            _ = try await host.handle(
                "workspace.apply",
                params: .object(["expectedRevision": .number(0), "operations": .array([])]),
                sessionID: "saved-agent"
            )
            XCTFail("saved agents must not manage the global workspace")
        } catch GizmoPlatformError.permissionRequired {}

        do {
            _ = try await host.handle(
                "gizmos.delete",
                params: .object([
                    "gizmoID": .string("user.managed"),
                    "expectedActiveRevision": .string("1"),
                    "expectedWorkspaceRevision": .number(0),
                ]),
                sessionID: "saved-agent"
            )
            XCTFail("saved agents must not manage the global library")
        } catch GizmoPlatformError.permissionRequired {}
    }

    @MainActor
    func testWorkspaceRejectsUnknownGizmoPlacements() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = GizmoHostTools(platform: GizmoPlatform(root: directory))

        do {
            _ = try await host.handle(
                "workspace.apply",
                params: .object([
                    "expectedRevision": .number(0),
                    "operations": .array([.object([
                        "op": .string("setEdge"),
                        "edge": .string("right"),
                        "gizmoIDs": .array([.string("missing.gizmo")]),
                    ])]),
                ]),
                sessionID: "home"
            )
            XCTFail("unknown gizmos must not create dead placements")
        } catch GizmoPlatformError.missingPackage(let id) {
            XCTAssertEqual(id, "missing.gizmo")
        }
    }

    @MainActor
    func testHomeActivatesOpensDeletesAndRestoresThroughOneLibrary() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let workspace = GizmoWorkspaceStore(root: directory)
        var opened: String?
        let library = GizmoLibraryService(
            packages: platform.packages,
            workspace: workspace,
            opener: { opened = $0.manifest.id }
        )
        let host = GizmoHostTools(platform: platform, library: library)
        let draft = try platform.packages.stage(manifest(), files: [:])
        try platform.packages.recordPreview(draft.id, runID: "preview", succeeded: true)

        let activated = try await host.handle(
            "gizmos.activate",
            params: .object([
                "draftID": .string(draft.id),
                "fingerprint": .string(draft.fingerprint),
                "expectedActiveRevision": .null,
            ]),
            sessionID: "home"
        )
        XCTAssertEqual(activated["items"]?.arrayValue?.first?["activeRevision"], .string("1"))

        _ = try await host.handle(
            "gizmos.open",
            params: .object(["gizmoID": .string("user.managed")]),
            sessionID: "home"
        )
        XCTAssertEqual(opened, "user.managed")

        let deleted = try await host.handle(
            "gizmos.delete",
            params: .object([
                "gizmoID": .string("user.managed"),
                "expectedActiveRevision": .string("1"),
                "expectedWorkspaceRevision": .number(0),
            ]),
            sessionID: "home"
        )
        XCTAssertEqual(deleted["items"]?.arrayValue?.count, 0)

        let restored = try await host.handle(
            "gizmos.restore",
            params: .object([
                "gizmoID": .string("user.managed"),
                "revision": .string("1"),
                "expectedWorkspaceRevision": .number(1),
            ]),
            sessionID: "home"
        )
        XCTAssertEqual(restored["items"]?.arrayValue?.first?["activeRevision"], .string("1"))
    }

    @MainActor
    func testInspectIncludesRevisionWorkspaceAndRecoveryMetadata() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let workspace = GizmoWorkspaceStore(root: directory)
        let host = GizmoHostTools(
            platform: platform,
            library: GizmoLibraryService(packages: platform.packages, workspace: workspace)
        )
        let draft = try platform.packages.stage(manifest(), files: [:])
        _ = try platform.packages.save(draft.id)

        let result = try await host.handle(
            "gizmos.inspect",
            params: .object(["gizmoID": .string("user.managed")]),
            sessionID: "home"
        )

        XCTAssertEqual(result["activeRevision"], .string("1"))
        XCTAssertEqual(result["workspaceRevision"], .number(0))
        XCTAssertEqual(result["editable"], .bool(true))
        XCTAssertEqual(result["deletable"], .bool(true))
        XCTAssertEqual(result["enabled"], .bool(true))
        XCTAssertEqual(result["availableRevisions"]?.arrayValue, [.string("1")])
    }

    @MainActor
    func testLegacyBundledGizmoCanBeInspectedEditedDisabledAndRestored() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let legacy = GizmoManifestV2(
            id: "builtin.legacy",
            revision: "legacy-1",
            name: "Legacy",
            origin: .bundled,
            operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Old"))]
        )
        platform.legacyPackages = [.init(manifest: legacy, directory: directory)]
        let host = GizmoHostTools(platform: platform)

        let inspected = try await host.handle(
            "gizmos.inspect",
            params: .object(["gizmoID": .string(legacy.id)]),
            sessionID: "home"
        )
        XCTAssertEqual(inspected["activeRevision"], .string("legacy-1"))

        var edited = legacy
        edited.revision = "2"
        edited.operations[0].execution.instruction = "New"
        let staged = try await host.handle(
            "gizmos.stage",
            params: .object(["manifest": try .init(encoding: edited)]),
            sessionID: "home"
        )
        let draftID = try XCTUnwrap(staged["draftID"]?.stringValue)
        try platform.packages.recordPreview(draftID, runID: "preview", succeeded: true)
        _ = try await host.handle(
            "gizmos.activate",
            params: .object([
                "draftID": .string(draftID),
                "fingerprint": try XCTUnwrap(staged["fingerprint"]),
                "expectedActiveRevision": .string("legacy-1"),
            ]),
            sessionID: "home"
        )
        XCTAssertEqual(try platform.packages.package(legacy.id).manifest.revision, "2")

        let deleted = try await host.handle(
            "gizmos.delete",
            params: .object([
                "gizmoID": .string(legacy.id),
                "expectedActiveRevision": .string("2"),
                "expectedWorkspaceRevision": .number(0),
            ]),
            sessionID: "home"
        )
        XCTAssertEqual(deleted["items"]?.arrayValue?.first?["enabled"], .bool(false))

        let restored = try await host.handle(
            "gizmos.restore",
            params: .object([
                "gizmoID": .string(legacy.id),
                "expectedWorkspaceRevision": .number(1),
            ]),
            sessionID: "home"
        )
        XCTAssertEqual(restored["items"]?.arrayValue?.first?["enabled"], .bool(true))
    }
}
