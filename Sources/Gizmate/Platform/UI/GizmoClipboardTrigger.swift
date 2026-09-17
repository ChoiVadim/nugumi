import Foundation
import UniformTypeIdentifiers
import GizmateToolAgentCore

/// Runs a placed resident's `lifecycle.onClipboardChange` operation on every
/// change of the clipboard, whether or not its panel is showing.
///
/// `onRefresh` runs only while a panel is showing, which is right for a
/// reading and wrong for a copy: "everything I copy today" cannot be built
/// from a poller that stops when the edge collapses, and copies made between
/// two-second polls were lost even while it ran (tester1 round 3, request 7).
/// A copy is an event, so here it is one.
///
/// Each run takes the path a shown panel's lifecycle takes, through a
/// `GizmoSurfaceModel` — the same state instance, the same approvals, the same
/// run index — with `mayRequestPermission: false`: a run nobody is watching
/// must never raise a consent card, so the gizmo has to have been approved
/// once already, by a run from its edge or by a harness's call. The run is
/// given the copy it is for: the operation's inputs named `text`,
/// `changeCount`, `image` and `file`, if it declares them, carry the text,
/// change count, picture and file seen at the moment of the change, and copies that
/// arrive during a run queue, one run each, in order (tester1 round 5, N2: a
/// run that read the pasteboard when it ran lost the copy before it).
@MainActor
final class GizmoClipboardTrigger {
    /// A copier faster than the runs can never queue more than this; the
    /// oldest goes first, since the newest is the one the person just made.
    static let queueLimit = 32

    private let platform: GizmoPlatform
    private let watcher: ClipboardWatcher
    /// Installed, placed and enabled, by manifest id; the app decides.
    private let placed: (String) -> Bool
    /// By gizmo id, rebuilt when the installed manifest changes.
    private var models: [String: GizmoSurfaceModel] = [:]
    private var pending: [String: [ClipboardChange]] = [:]

    init(platform: GizmoPlatform, watcher: ClipboardWatcher, placed: @escaping (String) -> Bool) {
        self.platform = platform
        self.watcher = watcher
        self.placed = placed
        watcher.onChange = { [weak self] change in self?.clipboardDidChange(change) }
    }

    /// The gizmos currently listening, for tests and for saying so.
    var gizmoIDs: [String] { models.keys.sorted() }

    /// Recomputes who listens. Called when the library or the workspace
    /// changes; with nobody listening, the pasteboard is not read at all.
    func refresh() {
        var next: [String: GizmoSurfaceModel] = [:]
        for package in platform.packages.packages {
            let manifest = package.manifest
            guard manifest.lifecycle?.onClipboardChange != nil, placed(manifest.id) else { continue }
            if let existing = models[manifest.id], existing.manifest == manifest {
                next[manifest.id] = existing
            } else {
                next[manifest.id] = GizmoSurfaceModel(platform: platform, manifest: manifest)
            }
        }
        models = next
        pending = pending.filter { models[$0.key] != nil }
        if models.isEmpty { watcher.stop() } else { watcher.start() }
    }

    func clipboardDidChange(_ change: ClipboardChange) {
        for id in models.keys {
            var queue = pending[id] ?? []
            queue.append(change)
            if queue.count > Self.queueLimit { queue.removeFirst(queue.count - Self.queueLimit) }
            pending[id] = queue
            drain(id)
        }
    }

    /// One run at a time per gizmo, each for the change at the head of its
    /// queue; the next starts when this one is idle.
    private func drain(_ id: String) {
        guard let model = models[id], !model.isRunning,
              let operationID = model.manifest.lifecycle?.onClipboardChange,
              let operation = model.manifest.operation(id: operationID),
              var queue = pending[id], !queue.isEmpty else { return }
        let change = queue.removeFirst()
        pending[id] = queue
        let bound = Self.inputs(for: change, operation: operation, imageDirectory: imageDirectory)
        model.run(operationID, bound: bound, mayRequestPermission: false, lifecycle: true)
        Task { @MainActor [weak self, weak model] in
            await model?.waitForIdle()
            // The picture lasted the run: a retained input is in the artifact
            // store by now, and one not retained is not kept, as no input is.
            if let path = bound["image"]?.value?["path"]?.stringValue { try? FileManager.default.removeItem(atPath: path) }
            guard let self, let model, self.models[id] === model else { return }
            self.drain(id)
        }
    }

    /// Where a copied picture is written for its run: under `Inputs`, which
    /// every surface run may read, so the platform keeps the path as it is
    /// rather than copying it once more.
    private var imageDirectory: URL { platform.inputsRoot.appendingPathComponent("clipboard", isDirectory: true) }

    /// What the operation asked to be told, by the four names the guide
    /// gives: the copied text (absent when the pasteboard holds no text),
    /// the change count, the copied picture (absent when it holds none) and
    /// the copied file (likewise).
    /// The operation inputs a clipboard change fills when declared; the
    /// surface draws no field for them (`GizmoSurfaceModel.uncoveredInputs`).
    nonisolated static let filledInputs: Set<String> = ["text", "changeCount", "image", "file"]

    /// `imageDirectory` is where the picture is written as a PNG file for
    /// an operation that declares `image`; nil binds no picture.
    static func inputs(for change: ClipboardChange, operation: GizmoOperationV2, imageDirectory: URL? = nil) -> [String: GizmoInputBindingV2] {
        var bound: [String: GizmoInputBindingV2] = [:]
        if operation.inputs.contains(where: { $0.name == "text" }), let text = change.text { bound["text"] = .inline(.string(text)) }
        if operation.inputs.contains(where: { $0.name == "changeCount" }) { bound["changeCount"] = .inline(.number(Double(change.changeCount))) }
        if operation.inputs.contains(where: { $0.name == "image" }), let image = change.image, let directory = imageDirectory,
           let file = try? Self.write(image, changeCount: change.changeCount, in: directory) {
            bound["image"] = .inline(.object(["path": .string(file.path), "mediaType": .string("image/png"),
                                              "name": .string("clipboard-\(change.changeCount).png"), "byteCount": .number(Double(image.count))]))
        }
        if operation.inputs.contains(where: { $0.name == "file" }), let file = change.file {
            bound["file"] = .inline(fileValue(file))
        }
        return bound
    }

    /// The shape the `file` input arrives in, for the guide and the refusal.
    nonisolated static let fileShape = "{path, name, mediaType?, byteCount?, isDirectory?}"

    /// The copied file as a record of where the person keeps it, never as a
    /// `file` port: a file port is copied into the run's workspace before the
    /// operation sees it, and a history that duplicated every copied video
    /// would fill the disk. The gizmo keeps this path, so the row drags out
    /// the person's own file.
    static func fileValue(_ url: URL) -> GizmoValueV2 {
        var object: [String: GizmoValueV2] = ["path": .string(url.path), "name": .string(url.lastPathComponent)]
        if let mediaType = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType { object["mediaType"] = .string(mediaType) }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        if let size = values?.fileSize { object["byteCount"] = .number(Double(size)) }
        if values?.isDirectory == true { object["isDirectory"] = .bool(true) }
        return .object(object)
    }

    private static func write(_ png: Data, changeCount: Int, in directory: URL) throws -> URL {
        let file = try GizmoDisk.ensure(directory).appendingPathComponent("\(changeCount)-\(UUID().uuidString).png")
        try png.write(to: file, options: .atomic)
        return file
    }
}
