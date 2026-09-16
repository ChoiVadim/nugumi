import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class GizmoWorkspaceLegacyProjectionTests: XCTestCase {
    @MainActor
    func testWorkspaceProjectsIntoRingEdgesOverridesAndShortcuts() throws {
        let suiteName = "gizmo-workspace-projection-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let ring = RingLayoutStore(defaults: defaults)
        let dock = DockStore(defaults: defaults)
        let overrides = BuiltInOverridesStore(defaults: defaults)
        let generated = GizmoManifestV2(
            id: "user.managed",
            revision: "1",
            name: "Managed",
            origin: .user,
            operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Run"))]
        )
        let explain = GizmoManifestV2(
            id: ToolRef.builtIn(.explain).storageID,
            revision: "legacy",
            name: "Explain",
            origin: .bundled,
            operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Run"))]
        )
        let shortcut = GizmoWorkspaceShortcut(
            kind: .combo,
            keyCode: 8,
            modifiers: NSEvent.ModifierFlags.control.rawValue,
            keyEquivalent: "c",
            keyDisplay: "C"
        )
        let workspace = GizmoWorkspaceV1(
            revision: 3,
            ring: .init(slots: [.gizmo("user.managed")]),
            edges: .init(
                left: [ToolRef.builtIn(.explain).storageID],
                dismissalByGizmo: [ToolRef.builtIn(.explain).storageID: .pinned]
            ),
            shortcuts: ["user.managed": shortcut],
            overrides: [
                ToolRef.builtIn(.explain).storageID: .init(
                    name: "Explain simply",
                    icon: "text.book.closed",
                    instruction: "Use plain language"
                ),
            ]
        )

        GizmoWorkspaceLegacyProjection.apply(
            workspace,
            ring: ring,
            dock: dock,
            overrides: overrides,
            manifests: [generated, explain],
            defaults: defaults
        )

        let generatedID = GizmoPresentation.toolID(generated.id)
        XCTAssertEqual(ring.layout.content(at: 0), .tool(generatedID))
        XCTAssertEqual(dock.items(on: .left), [ToolRef.builtIn(.explain).storageID])
        XCTAssertEqual(dock.dismissal(of: ToolRef.builtIn(.explain).storageID), .pinned)
        XCTAssertEqual(overrides.displayName(for: .explain), "Explain simply")
        XCTAssertEqual(ToolShortcutStore.shortcut(for: generatedID, defaults: defaults)?.keyDisplay, "C")
    }

    @MainActor
    func testCaptureUsesManifestIDsInsteadOfRendererProjectionIDs() throws {
        let suiteName = "gizmo-workspace-capture-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let ring = RingLayoutStore(defaults: defaults)
        let dock = DockStore(defaults: defaults)
        let overrides = BuiltInOverridesStore(defaults: defaults)
        let manifest = GizmoManifestV2(
            id: "user.semantic-id",
            revision: "1",
            name: "Semantic",
            origin: .user,
            operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Run"))]
        )
        let projectedID = GizmoPresentation.toolID(manifest.id)
        ring.assign(.tool(projectedID), to: 0)
        dock.dock(ToolRef.generated(projectedID).storageID, to: .right)

        let workspace = GizmoWorkspaceLegacyProjection.capture(
            ring: ring,
            dock: dock,
            overrides: overrides,
            manifests: [manifest],
            defaults: defaults
        )

        XCTAssertEqual(workspace.ring.slots.first, .gizmo("user.semantic-id"))
        XCTAssertEqual(workspace.edges.right, ["user.semantic-id"])
    }
}
