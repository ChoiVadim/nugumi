import Combine
import Foundation

@MainActor
final class GizmoWorkspaceStore: ObservableObject {
    typealias Writer = (GizmoWorkspaceV1, URL) throws -> Void

    @Published private(set) var workspace: GizmoWorkspaceV1
    let root: URL
    let fileURL: URL

    private let writer: Writer

    init(root: URL, writer: @escaping Writer = { try GizmoDisk.write($0, to: $1) }) {
        self.root = root
        fileURL = root
            .appendingPathComponent("Workspace", isDirectory: true)
            .appendingPathComponent("GizmoWorkspaceV1.json")
        self.writer = writer
        workspace = (try? GizmoDisk.read(GizmoWorkspaceV1.self, from: fileURL)) ?? .empty
    }

    func snapshot() -> GizmoWorkspaceV1 { workspace }

    @discardableResult
    func apply(expectedRevision: Int, operations: [GizmoWorkspaceOperation]) throws -> GizmoWorkspaceV1 {
        guard workspace.revision == expectedRevision else {
            throw GizmoWorkspaceError.staleRevision(expected: expectedRevision, actual: workspace.revision)
        }
        var candidate = workspace
        for operation in operations { try Self.apply(operation, to: &candidate) }
        candidate.revision += 1
        try Self.validate(candidate)
        try writer(candidate, fileURL)
        workspace = candidate
        return candidate
    }

    /// Used by coordinated package/workspace mutations to restore a persisted
    /// snapshot without weakening the expected-revision API exposed to callers.
    func restore(_ snapshot: GizmoWorkspaceV1) throws {
        try Self.validate(snapshot)
        try writer(snapshot, fileURL)
        workspace = snapshot
    }

    private static func apply(_ operation: GizmoWorkspaceOperation, to workspace: inout GizmoWorkspaceV1) throws {
        switch operation {
        case let .setRingSlot(path, index, item):
            guard path.count <= 2 else { throw GizmoWorkspaceError.invalidRingPath(path) }
            guard ringPathExists(path, in: workspace.ring) else { throw GizmoWorkspaceError.invalidRingPath(path) }
            let capacity = 8 * (path.count + 1)
            guard index >= 0, index < capacity else { throw GizmoWorkspaceError.invalidRingIndex(index) }
            if let folderID = path.last {
                guard let folderIndex = workspace.ring.folders.firstIndex(where: { $0.id == folderID }) else {
                    throw GizmoWorkspaceError.missingFolder(folderID)
                }
                set(item, at: index, in: &workspace.ring.folders[folderIndex].slots)
            } else {
                set(item, at: index, in: &workspace.ring.slots)
            }
        case let .upsertFolder(folder):
            if let index = workspace.ring.folders.firstIndex(where: { $0.id == folder.id }) {
                workspace.ring.folders[index] = folder
            } else {
                workspace.ring.folders.append(folder)
            }
        case let .removeFolder(id):
            workspace.ring.folders.removeAll { $0.id == id }
            replaceFolder(id, in: &workspace.ring.slots)
            for index in workspace.ring.folders.indices {
                replaceFolder(id, in: &workspace.ring.folders[index].slots)
            }
        case let .setEdge(edge, ids):
            workspace.edges[edge] = ids
            // A gizmo taken off its edge takes its dismissal mode with it,
            // as delete does; "take it off the edge" must not fail over a
            // setting that only meant anything while it was there (N12).
            let docked = Set(workspace.edges.allGizmoIDs)
            workspace.edges.dismissalByGizmo = workspace.edges.dismissalByGizmo.filter { docked.contains($0.key) }
        case let .setDismissal(id, dismissal):
            workspace.edges.dismissalByGizmo[id] = dismissal
        case let .setShortcut(id, shortcut):
            workspace.shortcuts[id] = shortcut
        case let .setOverride(id, override):
            workspace.overrides[id] = override
        case let .setBundledEnabled(id, enabled):
            var disabled = Set(workspace.disabledBundledGizmos)
            if enabled { disabled.remove(id) } else { disabled.insert(id) }
            workspace.disabledBundledGizmos = disabled.sorted()
        }
    }

    private static func set(_ item: GizmoWorkspaceRingItem, at index: Int, in slots: inout [GizmoWorkspaceRingItem]) {
        if slots.count <= index {
            slots.append(contentsOf: Array(repeating: .empty, count: index + 1 - slots.count))
        }
        slots[index] = item
    }

    private static func ringPathExists(_ path: [String], in ring: GizmoWorkspaceRing) -> Bool {
        guard let first = path.first else { return true }
        guard ring.slots.contains(.folder(first)) else { return false }
        for (parent, child) in zip(path, path.dropFirst()) {
            guard let folder = ring.folders.first(where: { $0.id == parent }),
                  folder.slots.contains(.folder(child))
            else { return false }
        }
        return ring.folders.contains { $0.id == path.last }
    }

    private static func replaceFolder(_ id: String, in slots: inout [GizmoWorkspaceRingItem]) {
        for index in slots.indices where slots[index] == .folder(id) { slots[index] = .empty }
    }

    static func validate(_ workspace: GizmoWorkspaceV1) throws {
        guard workspace.schemaVersion == 1 else {
            throw GizmoWorkspaceError.unsupportedSchemaVersion(workspace.schemaVersion)
        }
        let folderIDs = workspace.ring.folders.map(\.id)
        if let duplicate = firstDuplicate(in: folderIDs) { throw GizmoWorkspaceError.duplicateFolder(duplicate) }
        let folders = Set(folderIDs)

        var ringPlacements: [String] = []
        for item in workspace.ring.slots { try collect(item, folders: folders, placements: &ringPlacements) }
        for folder in workspace.ring.folders {
            for item in folder.slots { try collect(item, folders: folders, placements: &ringPlacements) }
        }
        if let duplicate = firstDuplicate(in: ringPlacements) {
            throw GizmoWorkspaceError.duplicateRingPlacement(duplicate)
        }
        try validateFolderGraph(workspace.ring)

        if let duplicate = firstDuplicate(in: workspace.edges.allGizmoIDs) {
            throw GizmoWorkspaceError.duplicateEdgePlacement(duplicate)
        }
        guard workspace.edges.top.count <= 1 else { throw GizmoWorkspaceError.multipleTopEdgeResidents }
        let docked = Set(workspace.edges.allGizmoIDs)
        if let invalid = workspace.edges.dismissalByGizmo.keys.first(where: { !docked.contains($0) }) {
            throw GizmoWorkspaceError.dismissalWithoutEdge(invalid)
        }

        var shortcutOwners: [GizmoWorkspaceShortcut: String] = [:]
        for (id, shortcut) in workspace.shortcuts {
            if let existing = shortcutOwners[shortcut] { throw GizmoWorkspaceError.shortcutCollision(existing, id) }
            shortcutOwners[shortcut] = id
        }
    }

    private static func collect(_ item: GizmoWorkspaceRingItem, folders: Set<String>, placements: inout [String]) throws {
        switch item {
        case .empty: break
        case .gizmo(let id): placements.append(id)
        case .folder(let id):
            guard folders.contains(id) else { throw GizmoWorkspaceError.missingFolder(id) }
            placements.append("folder:\(id)")
        }
    }

    private static func firstDuplicate<S: Sequence, T: Hashable>(in values: S) -> T? where S.Element == T {
        var seen: Set<T> = []
        for value in values where !seen.insert(value).inserted { return value }
        return nil
    }

    private static func validateFolderGraph(_ ring: GizmoWorkspaceRing) throws {
        let byID = Dictionary(uniqueKeysWithValues: ring.folders.map { ($0.id, $0) })
        let roots = ring.slots.compactMap { item -> String? in
            if case .folder(let id) = item { return id }
            return nil
        }
        func visit(_ id: String, depth: Int, stack: Set<String>) throws {
            guard depth <= 2 else { throw GizmoWorkspaceError.invalidLayout("Ring folders exceed the supported depth.") }
            guard !stack.contains(id) else { throw GizmoWorkspaceError.invalidLayout("Ring folders contain a cycle.") }
            guard let folder = byID[id] else { throw GizmoWorkspaceError.missingFolder(id) }
            var nextStack = stack
            nextStack.insert(id)
            for item in folder.slots {
                if case .folder(let child) = item { try visit(child, depth: depth + 1, stack: nextStack) }
            }
        }
        for root in roots { try visit(root, depth: 1, stack: []) }
    }
}
