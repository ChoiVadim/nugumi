import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class GizmoHostToolsManagementTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(
            FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-host-management-\(UUID().uuidString)")
        )
    }

    private func manifest(id: String = "user.managed", revision: String = "1", experience: GizmoExperienceV2 = .tool) -> GizmoManifestV2 {
        .init(
            id: id,
            revision: revision,
            name: "Managed",
            origin: .user,
            experience: experience,
            operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Run"))],
            // An edge takes apps only.
            views: experience == .app ? [.init(id: "v", component: "text")] : []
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
        let installed = try platform.packages.stage(manifest(experience: .app), files: [:])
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

    /// External agents over MCP share one session and manage the library.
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
        let installed = try platform.packages.stage(manifest(experience: .app), files: [:])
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
    }

    /// tester1 N2: `tools/list` documents a folder slot as `{kind, id?}`, the
    /// shape `setRingSlot.item` takes, but `upsertFolder` decoded the Swift
    /// enum's own encoding and refused it with "Invalid number of keys found".
    /// One codec serves both now, and `workspace_inspect` hands back the
    /// documented shape, so inspect → edit → apply needs no translation (F8).
    /// The older shape still applies, for an agent holding an inspect result
    /// from before.
    @MainActor
    func testUpsertFolderTakesTheDocumentedSlotShapeAndInspectReturnsIt() async throws {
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
                        "op": .string("upsertFolder"),
                        "folder": .object([
                            "id": .string("t1"), "name": .string("T1"), "icon": .string("folder"),
                            "slots": .array([
                                .object(["kind": .string("gizmo"), "id": .string("user.managed")]),
                                .object(["kind": .string("empty")]),
                            ]),
                        ]),
                    ]),
                    .object([
                        "op": .string("setRingSlot"),
                        "path": .array([]),
                        "index": .number(0),
                        "item": .object(["kind": .string("folder"), "id": .string("t1")]),
                    ]),
                ]),
            ]),
            sessionID: "mcp"
        )
        XCTAssertEqual(applied["revision"], .number(1))
        XCTAssertEqual(workspace.snapshot().ring.folders.first?.slots, [.gizmo("user.managed"), .empty])

        let inspected = try await host.handle("workspace.inspect", params: .object([:]), sessionID: "mcp")
        XCTAssertEqual(inspected["ring"]?["folders"]?.arrayValue?.first?["slots"]?.arrayValue, [
            .object(["kind": .string("gizmo"), "id": .string("user.managed")]),
            .object(["kind": .string("empty")]),
        ])
        XCTAssertEqual(inspected["ring"]?["slots"]?.arrayValue?.first, .object(["kind": .string("folder"), "id": .string("t1")]))

        let legacy = try await host.handle(
            "workspace.apply",
            params: .object([
                "expectedRevision": .number(1),
                "operations": .array([.object([
                    "op": .string("upsertFolder"),
                    "folder": .object([
                        "id": .string("t1"), "name": .string("T1"), "icon": .string("folder"),
                        "slots": .array([
                            .object(["empty": .object([:])]),
                            .object(["gizmo": .object(["_0": .string("user.managed")])]),
                        ]),
                    ]),
                ])]),
            ]),
            sessionID: "mcp"
        )
        XCTAssertEqual(legacy["revision"], .number(2))
        XCTAssertEqual(workspace.snapshot().ring.folders.first?.slots, [.empty, .gizmo("user.managed")])

        do {
            _ = try await host.handle(
                "workspace.apply",
                params: .object([
                    "expectedRevision": .number(2),
                    "operations": .array([.object([
                        "op": .string("upsertFolder"),
                        "folder": .object([
                            "id": .string("t1"), "name": .string("T1"), "icon": .string("folder"),
                            "slots": .array([.object(["kind": .string("widget"), "id": .string("x")])]),
                        ]),
                    ])]),
                ]),
                sessionID: "mcp"
            )
            XCTFail("an unknown kind must be refused")
        } catch let error as GizmoPlatformError {
            XCTAssertEqual(error, .execution("$.operations[0].folder.slots[0].kind: Expected one of empty, gizmo, folder but found \"widget\". The operation shapes are in workspace_apply's input schema."))
        }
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

        // Without a revision, a replaced bundled gizmo gets what shipped back (tester1 F32).
        let restored = try await host.handle(
            "gizmos.restore",
            params: .object([
                "gizmoID": .string(legacy.id),
                "expectedWorkspaceRevision": .number(1),
                "expectedActiveRevision": .string("2"),
            ]),
            sessionID: "home"
        )
        XCTAssertEqual(restored["items"]?.arrayValue?.first?["enabled"], .bool(true))
        XCTAssertEqual(restored["items"]?.arrayValue?.first?["activeRevision"], .string("legacy-1"))
        XCTAssertEqual(platform.packages.retainedRevisions(for: legacy.id), ["2"], "the edit is still retained")
    }

    /// F1 (tester1, 2026-09-16): the list was 29 full manifests, 77 KB, and
    /// the harness refused to read it. The list is the library at a glance;
    /// everything a manifest carries beyond identity and ports is inspect's.
    @MainActor
    func testListIsASummaryAndLeavesTheManifestBodyToInspect() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        let blob = String(repeating: "x", count: 16_000)
        var manifest = manifest(id: "user.listed")
        manifest.summary = "Counts words"
        manifest.icon = "textformat.123"
        manifest.experience = .app
        manifest.state = .init(defaultValue: .object(["items": .array([])]))
        manifest.views = [.init(id: "list", component: "list", bindings: ["items": .init(source: .state, path: ["items"])])]
        manifest.operations = [.init(
            id: "count", name: "Count", summary: "Count the words",
            inputs: [.init(name: "source", type: .text, acquisition: ["selection", "ask"]), .init(name: "files", type: .file, required: false, multiple: true)],
            outputs: [.init(name: "table", type: .table)],
            execution: .init(runtime: .native, capability: "legacy.execute", config: ["definition": .string(blob)]), capabilities: ["legacy.execute"]
        )]
        let installed = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(installed.id)

        let listed = try await host.handle("gizmos.list", params: .object([:]), sessionID: "mcp")
        let entry = try XCTUnwrap(listed["gizmos"]?.arrayValue?.first)
        XCTAssertEqual(entry["id"], .string("user.listed"))
        XCTAssertEqual(entry["name"], .string("Managed"))
        XCTAssertEqual(entry["summary"], .string("Counts words"))
        XCTAssertEqual(entry["icon"], .string("textformat.123"))
        XCTAssertEqual(entry["origin"], .string("user"))
        XCTAssertEqual(entry["experience"], .string("app"))
        XCTAssertEqual(entry["revision"], .string("1"))
        XCTAssertEqual(entry["operations"], .array([.object([
            "id": .string("count"), "name": .string("Count"), "summary": .string("Count the words"),
            "runtime": .string("native"), "capability": .string("legacy.execute"),
            "inputs": .array([
                .object(["name": .string("source"), "type": .string("text"), "required": .bool(true), "acquisition": .array([.string("selection"), .string("ask")])]),
                .object(["name": .string("files"), "type": .string("file"), "required": .bool(false), "multiple": .bool(true)]),
            ]),
            "outputs": .array([.object(["name": .string("table"), "type": .string("table"), "required": .bool(true)])]),
        ])]))
        XCTAssertEqual(Set(entry.objectValue?.keys.map { $0 } ?? []), ["id", "name", "summary", "icon", "origin", "experience", "revision", "operations", "enabled", "reachable"],
                       "views, state and execution config belong to inspect; lifecycle shows only when an app has one")
        let encoded = try JSONEncoder().encode(listed)
        XCTAssertLessThan(encoded.count, 1_000, "the 16 KB config blob must not reach the wire")

        let inspected = try await host.handle("gizmos.inspect", params: .object(["gizmoID": .string("user.listed")]), sessionID: "mcp")
        XCTAssertEqual(inspected["manifest"]?["operations"]?.arrayValue?.first?["execution"]?["config"]?["definition"], .string(blob), "inspect still carries the whole manifest")
    }

    /// F2: `runtimes` said prompt and python while the schema allowed native,
    /// and the native catalog was one sentence per capability with no ports.
    @MainActor
    func testCapabilitiesListNamesEveryRuntimeAndEachNativePort() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        let listed = try await host.handle("capabilities.list", params: .object([:]), sessionID: "mcp")
        XCTAssertEqual(listed["runtimes"], .array(GizmoRuntimeV2.allCases.map { .string($0.rawValue) }))
        XCTAssertTrue(listed["runtimes"]?.arrayValue?.contains(.string("native")) == true)
        let speak = try XCTUnwrap(listed["native"]?["delivery.speak"])
        XCTAssertEqual(speak["inputs"], .array([.object(["name": .string("text"), "types": .array([.string("text"), .string("markdown")])])]))
        XCTAssertEqual(speak["outputs"], .array([.object(["name": .string("text"), "types": .array([.string("text"), .string("markdown")])])]))
        XCTAssertEqual(speak["config"], .object(["rate": .string(GizmoSpeechRate.contract), "language": .string(GizmoSpeechLanguage.contract)]), "the two keys speak takes, with what each means")
        let extract = try XCTUnwrap(listed["native"]?["capture.extract"])
        XCTAssertEqual(extract["inputs"]?.arrayValue?.map { $0["name"] }, [.string("image")])
        XCTAssertEqual(extract["outputs"]?.arrayValue?.map { $0["name"] }, [.string("image"), .string("text"), .string("annotations")])
        XCTAssertNil(listed["native"]?["legacy.execute"], "nothing new is built on the compatibility executor")
        XCTAssertEqual(listed["guide"], .string(MCPInstructions.guidePointer), "the guide travels once, in initialize")
        XCTAssertTrue(MCPInstructions.text.contains("Runtime native:"))
        XCTAssertNotNil(listed["permissions"]?["execution.trusted-local"])
    }
}
