import Foundation
import GizmateToolAgentCore

/// The edges a fresh install starts with.
///
/// This file used to seed Mac Usage as well, as a `GizmateTool` in the legacy
/// store, for one reason: the kit could draw no meter and no chart and the
/// legacy `.surface` renderer could, so the one shipped gizmo that showed
/// readings had to be a legacy tool. The kit draws both now (DESIGN.md §21),
/// so Mac Usage is a bundled package like every other shipped gizmo
/// (`GizmoExamples`) and nothing here seeds a tool at all.
///
/// What is left is the arrangement, which is still a decision: a shipped
/// gizmo that lives nowhere never runs, and a default the user has to
/// excavate is not a default.
enum DefaultTools {
    /// Seed-once, not ensure-always: a user who moved or removed one of these
    /// has answered "do I want this here", and a launch must not re-ask. The
    /// key keeps its V1 name because its meaning did not change, and bumping
    /// it would re-dock what somebody already took off an edge.
    static let seededDefaultsKey = "defaultToolsSeededV1"

    /// Places the arrangement on the first launch that knows about it.
    @MainActor
    static func seed(dock: DockStore, defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: seededDefaultsKey) else { return }
        defaults.set(true, forKey: seededDefaultsKey)
        for (id, edge) in defaultEdges where dock.edge(of: id) == nil {
            dock.dock(id, to: edge)
        }
    }

    /// In the order they are docked, so an edge reads top to bottom as listed.
    /// Vadim's arrangement of 2026-09-17: Ask on the left, Note, the shipped
    /// Clipboard history and Mac Usage on the right, the folder hub on top.
    ///
    /// It is read twice: here on a first launch, and by
    /// `placeNewlyShippedGizmos` for a bundled gizmo this build ships for the
    /// first time, which reaches an install that ran the seed long ago.
    static let defaultEdges: [(String, DockEdge)] = [
        (ToolRef.builtIn(.ask).storageID, .left),
        (ToolRef.builtIn(.saveNote).storageID, .right),
        (GizmoPresentation.placementRef("bundled.clipboard-v2").storageID, .right),
        (GizmoPresentation.placementRef("bundled.mac-usage-v2").storageID, .right),
        (ToolRef.folderHub.storageID, .top),
    ]

    /// The workspace with every gizmo in `installed` the arrangement names
    /// put where it names it, or nil when there is nothing to place.
    ///
    /// `seed` covers a first launch. This covers the other case: a gizmo this
    /// build ships for the first time, reaching an install that ran the seed
    /// long ago and so would give it nowhere to be. One placement, at install,
    /// never repeated — a gizmo the workspace already places anywhere, the
    /// ring included, is left where the person put it.
    static func placing(_ installed: [String], in workspace: GizmoWorkspaceV1) -> GizmoWorkspaceV1? {
        var next = workspace
        var placed = false
        for id in installed where !next.places(id) {
            let ref = GizmoPresentation.placementRef(id).storageID
            guard let dock = defaultEdges.first(where: { $0.0 == ref })?.1,
                  let edge = GizmoWorkspaceEdge(rawValue: dock.rawValue) else { continue }
            // The workspace holds manifest ids and the dock holds
            // tool.<uuid> refs, which the projection canonicalises between
            // (GizmoWorkspaceLegacyProjection). The arrangement is keyed the
            // dock's way and the edge is written the workspace's.
            next.edges[edge].append(id)
            placed = true
        }
        guard placed else { return nil }
        next.revision += 1
        return next
    }
}
