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

    func artifact(_ reference: GizmoArtifactReferenceV2) throws -> GizmoArtifactV2 {
        guard let artifact = artifacts.first(where: { $0.id == reference.id && $0.revision == reference.revision }) else {
            throw GizmoPlatformError.missingArtifact(reference.id)
        }
        return artifact
    }

    func value(_ reference: GizmoArtifactReferenceV2) throws -> GizmoValueV2 {
        var value = try artifact(reference).value
        for component in reference.path {
            switch value {
            case .object(let object):
                guard let next = object[component] else { throw GizmoPlatformError.missingArtifact(reference.id) }
                value = next
            case .array(let array):
                // Stable row/item IDs take precedence; a numeric index is an
                // explicit fallback for arrays without identifiable records.
                if let item = array.first(where: { $0.platformObject?["id"]?.platformString == component }) {
                    value = item
                } else if let index = Int(component), array.indices.contains(index) { value = array[index] }
                else { throw GizmoPlatformError.missingArtifact(reference.id) }
            default: throw GizmoPlatformError.missingArtifact(reference.id)
            }
        }
        return value
    }

    func managedDirectory(_ reference: GizmoArtifactReferenceV2) throws -> URL {
        _ = try artifact(reference)
        return directory.appendingPathComponent(GizmoDisk.key(reference.id), isDirectory: true)
    }

    @discardableResult
    func publish(type: GizmoDataTypeV2, value: GizmoValueV2, multiple: Bool = false,
                 schema: GizmoValueV2? = nil,
                 producer: GizmoArtifactProducerV2, derivedFrom: [GizmoArtifactReferenceV2] = [],
                 fileRoots: [URL] = []) throws -> GizmoArtifactV2 {
        try value.validate(as: type, multiple: multiple, schema: schema)
        let id = UUID().uuidString
        let target = directory.appendingPathComponent(GizmoDisk.key(id), isDirectory: true)
        let pending = directory.appendingPathComponent(".pending-\(id)", isDirectory: true)
        _ = try GizmoDisk.ensure(pending)
        do {
            let imported = try importFiles(value, type: type, multiple: multiple, pending: pending,
                                           final: target, fileRoots: fileRoots)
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

    private func importFiles(_ value: GizmoValueV2, type: GizmoDataTypeV2, multiple: Bool,
                             pending: URL, final: URL, fileRoots: [URL]) throws -> GizmoValueV2 {
        if multiple, case .array(let values) = value {
            return .array(try values.map { try importFiles($0, type: type, multiple: false, pending: pending, final: final, fileRoots: fileRoots) })
        }
        if [.file, .image, .audio, .video].contains(type) {
            guard var object = value.platformObject, let path = object["path"]?.platformString else {
                throw GizmoPlatformError.incompatibleInput("file")
            }
            let source = try GizmoDisk.regularFile(URL(fileURLWithPath: path), within: fileRoots)
            let name = UUID().uuidString + "-" + source.lastPathComponent
            let relative = "files/" + name
            let destination = pending.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: destination)
            object["path"] = .string(final.appendingPathComponent(relative).path)
            if object["name"] == nil { object["name"] = .string(source.lastPathComponent) }
            return .object(object)
        }
        if type == .collection, case .array(let values) = value {
            return .array(try values.map { item in
                guard var object = item.platformObject, let name = object["type"]?.platformString,
                      let itemType = GizmoDataTypeV2(rawValue: name), let payload = object["value"] else {
                    throw GizmoPlatformError.incompatibleInput("collection")
                }
                object["value"] = try importFiles(payload, type: itemType, multiple: false, pending: pending, final: final, fileRoots: fileRoots)
                return .object(object)
            })
        }
        if type == .table {
            var table = try value.decode(GizmoTableValueV2.self)
            for index in table.rows.indices {
                for column in table.columns {
                    guard let cell = table.rows[index].values[column.name] else { continue }
                    table.rows[index].values[column.name] = try importFiles(cell, type: column.type, multiple: false,
                        pending: pending, final: final, fileRoots: fileRoots)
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
}
