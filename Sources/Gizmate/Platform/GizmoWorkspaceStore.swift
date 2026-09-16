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
            guard path.count <= 2, ringPathExists(path, in: workspace.ring) else {
                throw GizmoWorkspaceError.invalidRingPath(path, message: pathMessage(path, ring: workspace.ring))
            }
            let capacity = RingLayout.capacity(atDepth: path.count)
            guard index >= 0, index < capacity else {
                throw GizmoWorkspaceError.invalidRingIndex(index, message: indexMessage(index, path: path, ring: workspace.ring))
            }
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

    /// Where `path` stopped leading anywhere, and the ids it could have used:
    /// tester1 passed a folder's name and read only "The Ring path is invalid."
    private static func pathMessage(_ path: [String], ring: GizmoWorkspaceRing) -> String {
        let quoted = "[" + path.map { "\"\($0)\"" }.joined(separator: ", ") + "]"
        guard path.count <= 2 else {
            return "path \(quoted) is \(path.count) folders deep, and folders nest two deep: path is [] for the root ring, [folderID] for a folder in a root slot, or [folderID, childID] for a folder inside it."
        }
        var slots = ring.slots
        var walked: [String] = []
        for id in path {
            let here = folderList(in: slots, ring: ring)
            guard slots.contains(.folder(id)), let folder = ring.folders.first(where: { $0.id == id }) else {
                let place = walked.isEmpty ? "the root ring" : "folder \(describe(walked.last!, ring: ring))"
                let options = here.isEmpty ? "it holds no folder" : "its folders are " + here
                // A nested folder's path had to be worked out by hand from a
                // flat folders list (tester1 round 8 N10): say where it is.
                let tree = folderPaths(ring)
                var message = "path \(quoted) does not lead to a folder: \(place) has no folder slot with id \"\(id)\", and \(options)."
                if let found = tree.first(where: { $0.path.last == id }) { message += " \"\(id)\" is at path \(Self.quoted(found.path))." }
                if tree.contains(where: { $0.path.count > 1 }) {
                    message += " Every folder by its path: " + tree.map { "\(Self.quoted($0.path)) \"\($0.name)\"" }.joined(separator: ", ") + "."
                }
                return message + " path is folder ids from the root, never names."
            }
            walked.append(id)
            slots = folder.slots
        }
        return "path \(quoted) does not lead to a folder."
    }

    /// Every folder a person can reach, by the path that leads to it.
    nonisolated static func folderPaths(_ ring: GizmoWorkspaceRing) -> [(path: [String], name: String)] {
        var found: [(path: [String], name: String)] = []
        func walk(_ slots: [GizmoWorkspaceRingItem], under path: [String]) {
            for case .folder(let id) in slots where path.count < 2 && !path.contains(id) {
                guard let folder = ring.folders.first(where: { $0.id == id }) else { continue }
                found.append((path + [id], folder.name))
                walk(folder.slots, under: path + [id])
            }
        }
        walk(ring.slots, under: [])
        return found
    }

    /// The same, by folder id; a folder no slot shows has no entry.
    nonisolated static func folderPathsByID(_ ring: GizmoWorkspaceRing) -> [String: [String]] {
        Dictionary(folderPaths(ring).map { ($0.path[$0.path.count - 1], $0.path) }, uniquingKeysWith: { first, _ in first })
    }

    private static func quoted(_ path: [String]) -> String {
        "[" + path.map { "\"\($0)\"" }.joined(separator: ", ") + "]"
    }

    private static func folderList(in slots: [GizmoWorkspaceRingItem], ring: GizmoWorkspaceRing) -> String {
        slots.compactMap { item -> String? in
            guard case .folder(let id) = item else { return nil }
            return describe(id, ring: ring)
        }.joined(separator: ", ")
    }

    private static func describe(_ folderID: String, ring: GizmoWorkspaceRing) -> String {
        guard let name = ring.folders.first(where: { $0.id == folderID })?.name else { return "\"\(folderID)\"" }
        return "\"\(name)\" (id \"\(folderID)\")"
    }

    /// The capacity, what is free, and how a full ring grows: through a folder,
    /// which tester1 found only by guessing (round 3 F6).
    private static func indexMessage(_ index: Int, path: [String], ring: GizmoWorkspaceRing) -> String {
        let capacity = RingLayout.capacity(atDepth: path.count)
        let slots = path.last.flatMap { id in ring.folders.first { $0.id == id }?.slots } ?? ring.slots
        let place = path.last.map { "folder \(describe($0, ring: ring))" } ?? "The root ring"
        let quoted = "[" + path.map { "\"\($0)\"" }.joined(separator: ", ") + "]"
        let free = (0..<capacity).filter { $0 >= slots.count || slots[$0] == .empty }
        var message = "\(place) holds \(capacity) slots, index 0 to \(capacity - 1), so index \(index) is past its end. "
        message += free.isEmpty ? "All \(capacity) are taken. " : "Empty now: \(free.map(String.init).joined(separator: ", ")). "
        message += "setRingSlot replaces the item at an index below \(capacity). "
        if path.count < 2 {
            message += "For more room, upsertFolder a new folder {id, name, icon, slots} and setRingSlot {\"kind\": \"folder\", \"id\": <its id>} into a slot at path \(quoted); a folder there holds \(RingLayout.capacity(atDepth: path.count + 1))."
        } else {
            message += "Folders nest two deep, so this one cannot hold another folder; free a slot, or use a folder elsewhere."
        }
        return message.prefix(1).uppercased() + message.dropFirst()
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
            guard depth <= 2 else { throw GizmoWorkspaceError.invalidLayout("Ring folders nest two deep: a folder inside a folder cannot hold another folder.") }
            guard !stack.contains(id) else { throw GizmoWorkspaceError.invalidLayout("Ring folders contain a cycle.") }
            guard let folder = byID[id] else { throw GizmoWorkspaceError.missingFolder(id) }
            // upsertFolder took any number of slots, and the ring draws only
            // as many as the folder's orbit has.
            let capacity = RingLayout.capacity(atDepth: depth)
            if let last = folder.slots.lastIndex(where: { $0 != .empty }), last >= capacity {
                throw GizmoWorkspaceError.invalidLayout("Folder \(describe(id, ring: ring)) holds \(capacity) slots here, and its slots put an item at index \(last). Move the rest into a folder inside it: upsertFolder a new folder, and make one of these slots {\"kind\": \"folder\", \"id\": <its id>}.")
            }
            var nextStack = stack
            nextStack.insert(id)
            for item in folder.slots {
                if case .folder(let child) = item { try visit(child, depth: depth + 1, stack: nextStack) }
            }
        }
        if let last = ring.slots.lastIndex(where: { $0 != .empty }), last >= RingLayout.capacity(atDepth: 0) {
            throw GizmoWorkspaceError.invalidLayout("The root ring holds \(RingLayout.capacity(atDepth: 0)) slots, and an item is at index \(last). Put the rest in a folder.")
        }
        for root in roots { try visit(root, depth: 1, stack: []) }
    }
}
