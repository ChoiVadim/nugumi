import Foundation
import GizmateToolAgentCore

/// `image.markup`: the person draws on a picture they already have. "Keep my
/// screenshots in a grid, and when I press one let me draw on it in red"
/// (2026-10-07) could not be built: the red pen only ever drew over a fresh
/// capture of the screen, never over a file.
extension GizmoNativeExecutors {
    static let markupCapability = "image.markup"

    /// The marked picture is the run's image output and, when the picture
    /// is one the person keeps (its `originalPath`), a copy beside it named
    /// "<name> marked", never over it: a screenshot drawn over cannot be
    /// got back.
    static func markup(_ context: GizmoExecutionContext, draw: (URL) async throws -> Data?) async throws -> GizmoExecutionResult {
        guard let image = context.inputs["image"], let path = image["path"]?.stringValue else { throw GizmoPlatformError.missingInput("image") }
        guard !context.scope.headless else {
            throw GizmoPlatformError.execution("image.markup waits for the person to draw on the picture, and a run over MCP shows nothing on their screen. It runs from the ring, an edge or a resident's card.")
        }
        let file = try GizmoDisk.regularFile(URL(fileURLWithPath: path), within: context.scope.fileRoots)
        guard let marked = try await draw(file) else { throw CancellationError() }
        let original = image["originalPath"]?.stringValue.map { URL(fileURLWithPath: $0) }
        let name = (original ?? file).deletingPathExtension().lastPathComponent + " marked"
        let ext = marked.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "png" : "jpg"
        let kept = context.workspace.appendingPathComponent("\(name).\(ext)")
        try marked.write(to: kept)
        let value: GizmoValueV2 = .object(["path": .string(kept.path), "name": .string(kept.lastPathComponent),
                                           "mediaType": .string(ext == "png" ? "image/png" : "image/jpeg")])
        guard let folder = original?.deletingLastPathComponent(), FileManager.default.isWritableFile(atPath: folder.path) else {
            return .init(outputs: ["image": value], logs: "Marked up \(file.lastPathComponent).")
        }
        var saved = folder.appendingPathComponent("\(name).\(ext)")
        var copy = 2
        while FileManager.default.fileExists(atPath: saved.path) {
            saved = folder.appendingPathComponent("\(name) \(copy).\(ext)")
            copy += 1
        }
        try marked.write(to: saved)
        return .init(outputs: ["image": value], logs: "Saved \(saved.path).")
    }
}
