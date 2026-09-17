import Foundation
import GizmateToolAgentCore

/// Bundled examples are installed through the ordinary editable package store.
/// Resource filenames are unique because SwiftPM processes them into one bundle.
enum GizmoExamples {
    struct Package {
        let manifest: GizmoManifestV2
        let files: [String: Data]
    }

    /// Explain, Image Batch and Capture & Extract, the three examples; the
    /// Clipboard history and the four screenshot tools Vadim built over MCP on
    /// 2026-09-17 and asked to have shipped with his arrangement as the
    /// default. Reading Inbox left the same day. Mac Usage joined them the
    /// day the kit could draw a meter and a chart: it was the one shipped
    /// gizmo still seeded as a legacy tool, and it is now a package like
    /// every other, keeping the shape of its last minute in its own state
    /// rather than in a file in the temp dir.
    static let resourceNames = ["explain", "image-batch", "capture-extract", "clipboard", "mac-usage", "shot-area", "shot-screen", "shot-draw", "shot-marked"]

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

    /// Code that ships inside the app carries the app's own consent (the
    /// rule Mac Usage always had): a seeded package's requested capabilities
    /// are recorded as approved, so its first press from the ring raises no
    /// card. Whatever a person or an agent replaces it with is approved on
    /// its own terms, as any package is.
    @MainActor @discardableResult
    static func seed(into store: GizmoPackageStore) throws -> [String] {
        var installed: [String] = []
        for package in try packages() where try store.seed(package.manifest, files: package.files) {
            let snapshot = try store.package(package.manifest.id)
            try GizmoPackagePermission.approve(GizmoPlatform.requestedCapabilities(package.manifest), for: snapshot, root: store.root)
            installed.append(package.manifest.id)
        }
        return installed
    }
}
