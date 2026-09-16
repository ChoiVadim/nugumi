import AppKit
import Foundation
import GizmateToolAgentCore

/// Bridges the versioned workspace document to the existing Ring, Edges and
/// shortcut renderers. The JSON workspace is authoritative; these stores are
/// retained as presentation caches while their views are migrated incrementally.
@MainActor
enum GizmoWorkspaceLegacyProjection {
    static func capture(
        ring: RingLayoutStore,
        dock: DockStore,
        overrides: BuiltInOverridesStore,
        manifests: [GizmoManifestV2],
        defaults: UserDefaults = .standard
    ) -> GizmoWorkspaceV1 {
        let canonical = canonicalizer(manifests)
        let folders = ring.folders.map { folder in
            GizmoWorkspaceRingFolder(
                id: folder.id.uuidString,
                name: folder.name,
                icon: folder.symbolName,
                slots: folder.layout.slots.map { workspaceItem($0, canonical: canonical) }
            )
        }
        var edges = GizmoWorkspaceEdges()
        for edge in DockEdge.allCases {
            let workspaceEdge = GizmoWorkspaceEdge(rawValue: edge.rawValue)!
            edges[workspaceEdge] = dock.items(on: edge).map(canonical)
        }
        for (storageID, dismissal) in dock.dismissals {
            edges.dismissalByGizmo[canonical(storageID)] = .init(rawValue: dismissal.rawValue)
        }

        var shortcuts: [String: GizmoWorkspaceShortcut] = [:]
        for manifest in manifests {
            let reference = GizmoPresentation.placementRef(manifest.id)
            switch reference {
            case .builtIn(let action):
                if let shortcutAction = action.shortcutAction {
                    shortcuts[manifest.id] = workspaceShortcut(
                        GlobalShortcutStore.shortcut(for: shortcutAction, defaults: defaults)
                    )
                }
            case .generated(let id):
                if let shortcut = ToolShortcutStore.shortcut(for: id, defaults: defaults) {
                    shortcuts[manifest.id] = workspaceShortcut(shortcut)
                }
            case .folderHub:
                break
            }
        }

        let workspaceOverrides = Dictionary(uniqueKeysWithValues: overrides.overrides.map { action, value in
            (
                ToolRef.builtIn(action).storageID,
                GizmoWorkspaceOverride(
                    name: value.name,
                    icon: value.symbol,
                    instruction: value.prompt,
                    usesVoice: value.usesVoice,
                    usesNotes: value.usesNotes
                )
            )
        })
        return .init(
            ring: .init(
                slots: ring.layout.slots.map { workspaceItem($0, canonical: canonical) },
                folders: folders
            ),
            edges: edges,
            shortcuts: shortcuts,
            overrides: workspaceOverrides
        )
    }

    static func apply(
        _ workspace: GizmoWorkspaceV1,
        ring: RingLayoutStore,
        dock: DockStore,
        overrides: BuiltInOverridesStore,
        manifests: [GizmoManifestV2],
        defaults: UserDefaults = .standard
    ) {
        let folderIDs = Dictionary(uniqueKeysWithValues: workspace.ring.folders.map {
            ($0.id, legacyFolderID($0.id))
        })
        let legacyFolders = workspace.ring.folders.map { folder in
            RingFolder(
                id: folderIDs[folder.id]!,
                name: folder.name,
                symbolName: folder.icon,
                layout: RingLayout(slots: folder.slots.map { legacyItem($0, folderIDs: folderIDs) })
            )
        }
        ring.replaceFromWorkspace(
            layout: RingLayout(slots: workspace.ring.slots.map { legacyItem($0, folderIDs: folderIDs) }),
            folders: legacyFolders
        )

        var placement: [DockEdge: [String]] = [:]
        for edge in GizmoWorkspaceEdge.allCases {
            placement[DockEdge(rawValue: edge.rawValue)!] = workspace.edges[edge].map {
                GizmoPresentation.placementRef($0).storageID
            }
        }
        let dismissals = Dictionary(uniqueKeysWithValues: workspace.edges.dismissalByGizmo.compactMap { id, value in
            DockDismissal(rawValue: value.rawValue).map {
                (GizmoPresentation.placementRef(id).storageID, $0)
            }
        })
        dock.replaceFromWorkspace(placement: placement, dismissals: dismissals)

        var builtInOverrides: [RingActionID: BuiltInOverride] = [:]
        for (id, value) in workspace.overrides {
            guard case .builtIn(let action) = GizmoPresentation.placementRef(id) else { continue }
            builtInOverrides[action] = .init(
                name: value.name,
                symbol: value.icon,
                prompt: value.instruction,
                usesVoice: value.usesVoice,
                usesNotes: value.usesNotes
            )
        }
        overrides.replaceFromWorkspace(builtInOverrides)

        for manifest in manifests {
            switch GizmoPresentation.placementRef(manifest.id) {
            case .builtIn(let action):
                guard let shortcutAction = action.shortcutAction else { continue }
                defaults.removeObject(forKey: shortcutAction.defaultsKey)
            case .generated(let id):
                ToolShortcutStore.clear(for: id, defaults: defaults)
            case .folderHub:
                break
            }
        }
        for (id, value) in workspace.shortcuts {
            let shortcut = globalShortcut(value)
            guard shortcut.isValid else { continue }
            switch GizmoPresentation.placementRef(id) {
            case .builtIn(let action):
                if let shortcutAction = action.shortcutAction {
                    GlobalShortcutStore.set(shortcut, for: shortcutAction, defaults: defaults)
                }
            case .generated(let toolID):
                ToolShortcutStore.set(shortcut, for: toolID, defaults: defaults)
            case .folderHub:
                break
            }
        }
    }

    private static func canonicalizer(_ manifests: [GizmoManifestV2]) -> (String) -> String {
        let mapping = Dictionary(uniqueKeysWithValues: manifests.map {
            (GizmoPresentation.placementRef($0.id).storageID, $0.id)
        })
        return { mapping[$0] ?? $0 }
    }

    private static func workspaceItem(
        _ item: RingSlotContent,
        canonical: (String) -> String
    ) -> GizmoWorkspaceRingItem {
        switch item {
        case .empty: return .empty
        case .builtIn(let action): return .gizmo(canonical(ToolRef.builtIn(action).storageID))
        case .tool(let id): return .gizmo(canonical(ToolRef.generated(id).storageID))
        case .folder(let id): return .folder(id.uuidString)
        }
    }

    private static func legacyItem(
        _ item: GizmoWorkspaceRingItem,
        folderIDs: [String: UUID]
    ) -> RingSlotContent {
        switch item {
        case .empty: return .empty
        case .gizmo(let id):
            switch GizmoPresentation.placementRef(id) {
            case .builtIn(let action): return .builtIn(action)
            case .generated(let id): return .tool(id)
            case .folderHub: return .empty
            }
        case .folder(let id): return folderIDs[id].map(RingSlotContent.folder) ?? .empty
        }
    }

    private static func legacyFolderID(_ id: String) -> UUID {
        UUID(uuidString: id) ?? GizmoPresentation.toolID("workspace-folder:" + id)
    }

    private static func workspaceShortcut(_ shortcut: GlobalShortcut) -> GizmoWorkspaceShortcut {
        .init(
            kind: .init(rawValue: shortcut.kind.rawValue)!,
            keyCode: shortcut.keyCode,
            modifiers: shortcut.modifiers.rawValue,
            keyEquivalent: shortcut.keyEquivalent,
            keyDisplay: shortcut.keyDisplay
        )
    }

    private static func globalShortcut(_ shortcut: GizmoWorkspaceShortcut) -> GlobalShortcut {
        switch shortcut.kind {
        case .combo:
            return .init(
                keyCode: shortcut.keyCode,
                modifiers: NSEvent.ModifierFlags(rawValue: shortcut.modifiers),
                keyEquivalent: shortcut.keyEquivalent,
                keyDisplay: shortcut.keyDisplay
            )
        case .doubleTap:
            return .init(doubleTapModifier: NSEvent.ModifierFlags(rawValue: shortcut.modifiers))
        case .mouseButton:
            return .init(mouseButton: shortcut.keyCode)
        case .trackpadTap:
            return .init(trackpadTap: shortcut.keyCode)
        }
    }
}
