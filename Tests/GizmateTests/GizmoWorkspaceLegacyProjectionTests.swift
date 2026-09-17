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

    /// 2026-09-17: a ring arranged in the Ring page reverted at the next
    /// restart, because the page wrote the legacy store and the workspace,
    /// applied back at launch, never heard. The round trip an edit needs:
    /// apply a workspace to the stores, change the store the way the page
    /// does, capture, and the captured ring is the page's; apply the
    /// workspace again and the capture is identical, so nothing is written.
    @MainActor
    func testARingPageEditCapturesIntoTheWorkspaceAndAnApplyRoundTripsToTheSame() throws {
        let suiteName = "gizmo-workspace-capture-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let ring = RingLayoutStore(defaults: defaults)
        let dock = DockStore(defaults: defaults)
        let overrides = BuiltInOverridesStore(defaults: defaults)
        let explain = GizmoManifestV2(id: ToolRef.builtIn(.explain).storageID, revision: "legacy", name: "Explain", origin: .bundled,
                                      operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Run"))])
        let ask = GizmoManifestV2(id: ToolRef.builtIn(.ask).storageID, revision: "legacy", name: "Ask", origin: .bundled,
                                  operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Run"))])
        // Eight slots, the root ring's own count: the store pads a shorter
        // one, so a shorter fixture would round-trip to a different document.
        let workspace = GizmoWorkspaceV1(revision: 7, ring: .init(slots: [.gizmo(explain.id)] + Array(repeating: .empty, count: 7)),
                                         edges: .init(top: [ToolRef.folderHub.storageID]))
        var changes = 0
        ring.onChange = { changes += 1 }
        func capture() -> GizmoWorkspaceV1 {
            GizmoWorkspaceLegacyProjection.capture(ring: ring, dock: dock, overrides: overrides, manifests: [explain, ask], defaults: defaults)
        }
        GizmoWorkspaceLegacyProjection.apply(workspace, ring: ring, dock: dock, overrides: overrides, manifests: [explain, ask], defaults: defaults)
        XCTAssertEqual(changes, 1, "an apply fires the store's hook once; the capture it triggers must find nothing to write")
        XCTAssertEqual(capture().ring, workspace.ring)
        XCTAssertEqual(capture().edges.top, [ToolRef.folderHub.storageID], "the folder hub round-trips by its id")

        // The Ring page puts Ask in the empty slot.
        ring.assign(.builtIn(.ask), to: 1)
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(capture().ring.slots, [.gizmo(explain.id), .gizmo(ask.id)] + Array(repeating: .empty, count: 6), "the page's edit is what the workspace gets")
    }
}
