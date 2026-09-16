import Combine
import Foundation
import GizmateToolAgentCore

@MainActor
final class GizmoArtifactStore: ObservableObject {
    @Published private(set) var artifacts: [GizmoArtifactV2] = []
    let directory: URL

    init(directory: URL) {
        self.directory = directory
        let entries = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        artifacts = entries.compactMap { try? GizmoDisk.read(GizmoArtifactV2.self, from: $0.appendingPathComponent("artifact.json")) }
            .sorted { ($0.createdAt ?? "") < ($1.createdAt ?? "") }
    }

    /// "No longer available" used to cover an unknown id, a wrong revision
    /// and a path that did not resolve alike (tester1 F37); each now says
    /// which, and what would have resolved.
    func artifact(_ reference: GizmoArtifactReferenceV2) throws -> GizmoArtifactV2 {
        let revisions = artifacts.filter { $0.id == reference.id }
        guard !revisions.isEmpty else {
            throw GizmoPlatformError.execution("No artifact \(reference.id) exists. artifacts_list names the ones this session can use.")
        }
        guard let artifact = revisions.first(where: { $0.revision == reference.revision }) else {
            let latest = revisions.map(\.revision).max { $0.localizedStandardCompare($1) == .orderedAscending } ?? "1"
            throw GizmoPlatformError.execution("Artifact \(reference.id) has no revision \"\(reference.revision)\"; its latest is \"\(latest)\". Call artifacts_read again with that revision or none.")
        }
        return artifact
    }

    func value(_ reference: GizmoArtifactReferenceV2) throws -> GizmoValueV2 {
        let artifact = try artifact(reference)
        var value = artifact.value
        for (depth, component) in reference.path.enumerated() {
            func unresolved(_ available: String) -> GizmoPlatformError {
                let resolved = reference.path.prefix(depth).map { "\"\($0)\"" }.joined(separator: ", ")
                let level = depth == 0 ? "the top level" : "[\(resolved)]"
                return .execution("Path \"\(component)\" does not resolve in artifact \(reference.id) (\(artifact.type.rawValue)) at \(level); \(available). Call artifacts_read again with a path from those.")
            }
            switch value {
            case .object(let object):
                guard let next = object[component] else { throw unresolved("keys there: " + object.keys.sorted().prefix(20).joined(separator: ", ")) }
                value = next
            case .array(let array):
                // Stable row/item IDs take precedence; a numeric index is an
                // explicit fallback for arrays without identifiable records.
                if let item = array.first(where: { $0.platformObject?["id"]?.platformString == component }) {
                    value = item
                } else if let index = Int(component), array.indices.contains(index) { value = array[index] }
                else {
                    let ids = array.prefix(20).compactMap { $0.platformObject?["id"]?.platformString }
                    throw unresolved(ids.isEmpty ? "indices there: 0 to \(max(array.count - 1, 0))" : "ids there: " + ids.joined(separator: ", "))
                }
            default: throw unresolved("\(value.kindName) has no fields")
            }
        }
        return value
    }

    func managedDirectory(_ reference: GizmoArtifactReferenceV2) throws -> URL {
        _ = try artifact(reference)
        return directory.appendingPathComponent(GizmoDisk.key(reference.id), isDirectory: true)
    }

    /// Drops an artifact with its files, on disk and in memory.
    func remove(_ artifactID: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(GizmoDisk.key(artifactID), isDirectory: true))
        artifacts.removeAll { $0.id == artifactID }
    }

    @discardableResult
    func publish(type: GizmoDataTypeV2, value: GizmoValueV2, multiple: Bool = false,
                 schema: GizmoValueV2? = nil,
                 producer: GizmoArtifactProducerV2, derivedFrom: [GizmoArtifactReferenceV2] = [],
                 fileRoots: [URL] = [], recordingOriginalPaths: Bool = false) throws -> GizmoArtifactV2 {
        try value.validate(as: type, multiple: multiple, schema: schema)
        let id = UUID().uuidString
        let target = directory.appendingPathComponent(GizmoDisk.key(id), isDirectory: true)
        let pending = directory.appendingPathComponent(".pending-\(id)", isDirectory: true)
        _ = try GizmoDisk.ensure(pending)
        do {
            let imported = try Self.importFiles(value, type: type, multiple: multiple, pending: pending,
                                           final: target, fileRoots: fileRoots, recordingOriginalPaths: recordingOriginalPaths)
            let artifact = GizmoArtifactV2(id: id, type: type, value: imported, multiple: multiple, schema: schema,
                                          producer: producer, derivedFrom: derivedFrom,
                                          createdAt: ISO8601DateFormatter().string(from: Date()))
            try GizmoDisk.write(artifact, to: pending.appendingPathComponent("artifact.json"))
            try FileManager.default.moveItem(at: pending, to: target)
            artifacts.append(artifact)
            return artifact
        } catch {
            try? FileManager.default.removeItem(at: pending)
            throw error
        }
    }

    /// `recordingOriginalPaths` is for a run's inputs: the person's file is
    /// where they keep it, and a script that is only handed the copy reveals
    /// Gizmate's storage instead (tester1 round 3 F4). An output file's source
    /// is the run's scratch workspace, which is gone once the run ends, so it
    /// records nothing.
    /// Also how a run holds an input it does not keep: copied into the run's
    /// workspace, where `pending` and `final` are the same directory.
    static func importFiles(_ value: GizmoValueV2, type: GizmoDataTypeV2, multiple: Bool,
                            pending: URL, final: URL, fileRoots: [URL], recordingOriginalPaths: Bool) throws -> GizmoValueV2 {
        func child(_ value: GizmoValueV2, _ type: GizmoDataTypeV2) throws -> GizmoValueV2 {
            try importFiles(value, type: type, multiple: false, pending: pending, final: final, fileRoots: fileRoots, recordingOriginalPaths: recordingOriginalPaths)
        }
        if multiple, case .array(let values) = value {
            return .array(try values.map { try child($0, type) })
        }
        if [.file, .image, .audio, .video].contains(type) {
            guard var object = value.platformObject, let path = object["path"]?.platformString else {
                throw GizmoPlatformError.incompatibleInput("file")
            }
            // An input's folder is not copied: a repository or a photo library
            // is the place a script lists, reads and writes beside, so path and
            // originalPath are both the folder (tester1 round 12, N5).
            if recordingOriginalPaths, type == .file, GizmoDisk.isFolder(URL(fileURLWithPath: path)) {
                _ = try GizmoDisk.fileOrFolder(URL(fileURLWithPath: path), within: fileRoots, allowsFolder: true)
                object["isDirectory"] = .bool(true)
                object["originalPath"] = .string(path)
                if object["name"] == nil { object["name"] = .string(URL(fileURLWithPath: path).lastPathComponent) }
                return .object(object)
            }
            object["isDirectory"] = nil
            let source = try GizmoDisk.regularFile(URL(fileURLWithPath: path), within: fileRoots)
            let name = UUID().uuidString + "-" + source.lastPathComponent
            let relative = "files/" + name
            let destination = pending.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: destination)
            object["path"] = .string(final.appendingPathComponent(relative).path)
            if object["name"] == nil { object["name"] = .string(source.lastPathComponent) }
            // As the caller wrote it: resolving /private/tmp to /tmp made an agent
            // see a different file than it sent (tester1 round 5 N8).
            if recordingOriginalPaths, object["originalPath"] == nil { object["originalPath"] = .string(path) }
            return .object(object)
        }
        if type == .collection, case .array(let values) = value {
            return .array(try values.map { item in
                guard var object = item.platformObject, let name = object["type"]?.platformString,
                      let itemType = GizmoDataTypeV2(rawValue: name), let payload = object["value"] else {
                    throw GizmoPlatformError.incompatibleInput("collection")
                }
                object["value"] = try child(payload, itemType)
                return .object(object)
            })
        }
        if type == .table {
            var table = try value.decode(GizmoTableValueV2.self)
            for index in table.rows.indices {
                for column in table.columns {
                    guard let cell = table.rows[index].values[column.name] else { continue }
                    table.rows[index].values[column.name] = try child(cell, column.type)
                }
            }
            return try .init(encoding: table)
        }
        return value
    }
}

extension GizmoValueV2 {
    var platformString: String? { if case .string(let value) = self { return value }; return nil }
    var platformObject: [String: Self]? { if case .object(let value) = self { return value }; return nil }
    var platformArray: [Self]? { if case .array(let value) = self { return value }; return nil }
    var platformNumber: Double? { if case .number(let value) = self { return value }; return nil }
    var platformBool: Bool? { if case .bool(let value) = self { return value }; return nil }
    var platformText: String {
        if let text = platformString { return text }
        return (try? String(decoding: GizmoDisk.encode(self), as: UTF8.self)) ?? ""
    }

    /// The value as one short JSON line for an error message.
    var platformPreview: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        return json.count > 80 ? String(json.prefix(80)) + "…" : json
    }
}
