import Foundation

/// Where a gizmo lived when it was deleted, kept so a restore can put it
/// back (tester1 F20). Deleting empties its ring slots and edges; without
/// this, a restored gizmo is installed and reachable from nowhere.
struct GizmoRemovedPlacement: Codable, Equatable, Sendable {
    struct RingSlot: Codable, Equatable, Sendable {
        var path: [String]
        var index: Int
    }

    var ringSlots: [RingSlot] = []
    /// Edge name to the index the gizmo had on it.
    var edges: [String: Int] = [:]
    var dismissal: GizmoWorkspaceDismissal?
    var shortcut: GizmoWorkspaceShortcut?
    var override: GizmoWorkspaceOverride?

    init(of gizmoID: String, in workspace: GizmoWorkspaceV1) {
        for (index, item) in workspace.ring.slots.enumerated() where item == .gizmo(gizmoID) {
            ringSlots.append(.init(path: [], index: index))
        }
        let paths = GizmoWorkspaceStore.folderPathsByID(workspace.ring)
        for folder in workspace.ring.folders {
            guard let path = paths[folder.id] else { continue }
            for (index, item) in folder.slots.enumerated() where item == .gizmo(gizmoID) {
                ringSlots.append(.init(path: path, index: index))
            }
        }
        for edge in GizmoWorkspaceEdge.allCases {
            if let index = workspace.edges[edge].firstIndex(of: gizmoID) { edges[edge.rawValue] = index }
        }
        dismissal = workspace.edges.dismissalByGizmo[gizmoID]
        shortcut = workspace.shortcuts[gizmoID]
        override = workspace.overrides[gizmoID]
    }

    /// The operations that put the gizmo back into whatever is still free.
    /// A slot somebody filled since is left alone; an edge is rejoined at
    /// the old index or the end; a shortcut another gizmo took is dropped.
    func restoreOperations(for gizmoID: String, in workspace: GizmoWorkspaceV1) -> [GizmoWorkspaceOperation] {
        var operations: [GizmoWorkspaceOperation] = []
        for slot in ringSlots {
            let slots = slot.path.isEmpty ? workspace.ring.slots : workspace.ring.folders.first { $0.id == slot.path.last }?.slots
            guard let slots, slots.indices.contains(slot.index), slots[slot.index] == .empty,
                  slot.path.isEmpty || GizmoWorkspaceStore.folderPathsByID(workspace.ring)[slot.path[slot.path.count - 1]] == slot.path else { continue }
            operations.append(.setRingSlot(path: slot.path, index: slot.index, item: .gizmo(gizmoID)))
        }
        var onEdge = workspace.edges.allGizmoIDs.contains(gizmoID)
        for (name, index) in edges.sorted(by: { $0.key < $1.key }) where !onEdge {
            guard let edge = GizmoWorkspaceEdge(rawValue: name) else { continue }
            var residents = workspace.edges[edge]
            if edge == .top, !residents.isEmpty { continue }
            residents.insert(gizmoID, at: min(index, residents.count))
            operations.append(.setEdge(edge: edge, gizmoIDs: residents))
            onEdge = true
        }
        if onEdge, let dismissal { operations.append(.setDismissal(gizmoID: gizmoID, dismissal: dismissal)) }
        if let shortcut, !workspace.shortcuts.contains(where: { $0.key != gizmoID && $0.value == shortcut }) {
            operations.append(.setShortcut(gizmoID: gizmoID, shortcut: shortcut))
        }
        if let override { operations.append(.setOverride(gizmoID: gizmoID, override: override)) }
        return operations
    }
}
