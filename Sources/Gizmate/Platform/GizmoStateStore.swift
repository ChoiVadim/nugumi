import Combine
import Foundation
import GizmateToolAgentCore

struct GizmoStateSnapshot: Codable, Equatable, Sendable {
    let instanceID: String
    let version: Int
    let revision: Int
    let value: GizmoValueV2
    let requests: [String: String]
}

/// Compare-and-swap on the main actor: an old operation can preserve its
/// result artifact, but cannot overwrite an item edited after it started.
@MainActor
final class GizmoStateStore: ObservableObject {
    @Published private(set) var states: [String: GizmoStateSnapshot] = [:]
    let directory: URL

    init(directory: URL) { self.directory = directory }

    func state(instanceID: String, definition: GizmoStateDefinitionV2? = nil) throws -> GizmoStateSnapshot {
        if let cached = states[instanceID] { return try compatible(cached, with: definition) }
        let file = path(instanceID)
        if FileManager.default.fileExists(atPath: file.path) {
            let loaded = try compatible(GizmoDisk.read(GizmoStateSnapshot.self, from: file), with: definition)
            states[instanceID] = loaded
            return loaded
        }
        let initial = GizmoStateSnapshot(instanceID: instanceID, version: definition?.version ?? 1,
                                         revision: 0, value: definition?.defaultValue ?? .object([:]), requests: [:])
        if definition?.persistence != .session { try GizmoDisk.write(initial, to: file) }
        states[instanceID] = initial
        return initial
    }

    func beginRequest(instanceID: String, itemID: String, requestID: String,
                      definition: GizmoStateDefinitionV2? = nil) throws -> GizmoStateSnapshot {
        let current = try state(instanceID: instanceID, definition: definition)
        var requests = current.requests
        requests[itemID] = requestID
        let next = GizmoStateSnapshot(instanceID: instanceID, version: current.version, revision: current.revision,
                                     value: current.value, requests: requests)
        if definition?.persistence != .session { try GizmoDisk.write(next, to: path(instanceID)) }
        states[instanceID] = next
        return next
    }

    @discardableResult
    func update(instanceID: String, expectedRevision: Int, value: GizmoValueV2,
                itemID: String? = nil, requestID: String? = nil,
                definition: GizmoStateDefinitionV2? = nil) throws -> GizmoStateSnapshot {
        let current = try state(instanceID: instanceID, definition: definition)
        guard current.revision == expectedRevision else {
            // A run's item conflict keeps its result in run history; a direct
            // update has nothing to keep and needs the revision to retry with.
            throw itemID == nil ? GizmoPlatformError.staleStateRevision(expected: expectedRevision, actual: current.revision) : .staleState
        }
        if let itemID {
            guard let requestID, current.requests[itemID] == requestID else { throw GizmoPlatformError.staleState }
        }
        try value.validate()
        if let schema = definition?.schema { try value.validate(as: .record, schema: schema) }
        else if let shape = definition?.defaultValue { try Self.validate(value, like: shape) }
        // A value equal to the current one is a no-op: no write, no new
        // revision. A resident polling the clipboard every two seconds wrote
        // the same list back each time and bumped the revision each time, so
        // an agent's state_update with the revision it had just read was stale
        // within seconds (tester1 round 3, request 7).
        if value == current.value { return current }
        let next = GizmoStateSnapshot(instanceID: instanceID, version: current.version, revision: current.revision + 1,
                                     value: value, requests: current.requests)
        if definition?.persistence != .session { try GizmoDisk.write(next, to: path(instanceID)) }
        states[instanceID] = next
        return next
    }

    /// Schema changes require an explicit migration operation. Keeping old
    /// state intact is safer than replacing it with a new default silently.
    func migrate(instanceID: String, fromVersion: Int, expectedRevision: Int,
                 value: GizmoValueV2, to definition: GizmoStateDefinitionV2) throws -> GizmoStateSnapshot {
        let current = try state(instanceID: instanceID)
        guard current.version == fromVersion, current.revision == expectedRevision,
              definition.version > fromVersion else { throw GizmoPlatformError.staleState }
        try value.validate(as: .record, schema: definition.schema)
        let next = GizmoStateSnapshot(instanceID: instanceID, version: definition.version,
            revision: current.revision + 1, value: value, requests: [:])
        if definition.persistence != .session { try GizmoDisk.write(next, to: path(instanceID)) }
        states[instanceID] = next
        return next
    }

    /// Drops an instance's state, on disk and in memory.
    func remove(instanceID: String) {
        try? FileManager.default.removeItem(at: path(instanceID))
        states[instanceID] = nil
    }

    func exists(instanceID: String) -> Bool {
        states[instanceID] != nil || FileManager.default.fileExists(atPath: path(instanceID).path)
    }

    /// Every instance whose ID starts with `prefix`, in memory or on disk.
    /// Files are named by a hash of the ID, so the ID is read back from
    /// each snapshot; there are few of them.
    func instanceIDs(prefix: String) -> [String] {
        var found = Set(states.keys.filter { $0.hasPrefix(prefix) })
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            if let snapshot = try? GizmoDisk.read(GizmoStateSnapshot.self, from: file), snapshot.instanceID.hasPrefix(prefix) {
                found.insert(snapshot.instanceID)
            }
        }
        return found.sorted()
    }

    /// With no schema declared, the default value is the declared shape: the
    /// value is an object, and every key the default has keeps its kind
    /// (null allowed). A string stored over `{count: 0}` had the edge
    /// rendering from a shape its views never knew (tester1 F34).
    static func validate(_ value: GizmoValueV2, like shape: GizmoValueV2, path: String = "$") throws {
        guard let fields = shape.objectValue else { return }
        guard let object = value.objectValue else {
            throw GizmoPlatformError.stateShape(path: path, expected: "an object like the app's default state \(shape.platformPreview)", found: value.kindName)
        }
        for (key, expected) in fields {
            guard let actual = object[key], actual != .null, expected != .null else { continue }
            let same: Bool
            switch (expected, actual) {
            case (.object, .object), (.array, .array), (.string, .string), (.number, .number), (.bool, .bool): same = true
            default: same = false
            }
            guard same else {
                throw GizmoPlatformError.stateShape(path: "\(path).\(key)", expected: "\(expected.kindName) (the app's default state has \(key): \(expected.platformPreview))", found: actual.kindName)
            }
            if case .object = expected { try validate(actual, like: expected, path: "\(path).\(key)") }
        }
    }

    private func compatible(_ state: GizmoStateSnapshot, with definition: GizmoStateDefinitionV2?) throws -> GizmoStateSnapshot {
        if let version = definition?.version, state.version != version {
            throw GizmoPlatformError.execution("This app's saved data requires a migration before the new version can run.")
        }
        return state
    }

    private func path(_ id: String) -> URL { directory.appendingPathComponent(GizmoDisk.key(id) + ".json") }
}
