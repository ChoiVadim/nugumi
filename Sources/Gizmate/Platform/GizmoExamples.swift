import Foundation
import GizmateToolAgentCore

/// Bundled examples are installed through the ordinary editable package store.
/// Resource filenames are unique because SwiftPM processes them into one bundle.
enum GizmoExamples {
    struct Package {
        let manifest: GizmoManifestV2
        let files: [String: Data]
    }

    static let resourceNames = ["explain", "image-batch", "reading-inbox", "capture-extract"]

    static func packages() throws -> [Package] {
        try resourceNames.map { name in
            guard let manifestURL = GizmateResources.bundle.url(forResource: name + ".gizmo", withExtension: "json") else {
                throw GizmoPlatformError.execution("Missing bundled gizmo: " + name)
            }
            let manifest = try JSONDecoder().decode(GizmoManifestV2.self, from: Data(contentsOf: manifestURL))
            try manifest.validate()
            try GizmoComponentCatalog.validate(manifest)
            var files: [String: Data] = [:]
            for entry in Set(manifest.operations.compactMap(\.execution.entry)) {
                let path = entry as NSString
                guard let url = GizmateResources.bundle.url(forResource: path.deletingPathExtension, withExtension: path.pathExtension) else {
                    throw GizmoPlatformError.execution("Missing bundled gizmo file: " + entry)
                }
                files[entry] = try Data(contentsOf: url)
            }
            return Package(manifest: manifest, files: files)
        }
    }

    /// The revision each example shipped at: what `gizmos_restore` brings
    /// back once an agent has replaced one.
    static let shippedRevisions: [String: String] = Dictionary(
        uniqueKeysWithValues: ((try? packages()) ?? []).map { ($0.manifest.id, $0.manifest.revision) })

    @MainActor @discardableResult
    static func seed(into store: GizmoPackageStore) throws -> [String] {
        var installed: [String] = []
        for package in try packages() {
            if try store.seed(package.manifest, files: package.files) { installed.append(package.manifest.id) }
        }
        return installed
    }
}
