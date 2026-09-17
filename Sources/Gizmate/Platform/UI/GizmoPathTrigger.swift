import Foundation
import GizmateToolAgentCore

/// Runs a placed resident's `lifecycle.onPathChange` operation shortly after
/// anything is added to, removed from or renamed in the folder it watches.
///
/// The clipboard already had a lifecycle of its own, and a folder is the
/// other thing a person points at and says "when something lands here". Until
/// now the only way to notice was an interval that listed the folder every
/// few seconds and compared, which is a uv run per few seconds, forever, to
/// learn nothing almost every time.
///
/// One `DispatchSource` per watching gizmo, on the folder's own descriptor.
/// That is the folder itself and not what is under it: a change inside a
/// subfolder is not one here. Recursion would mean FSEvents, a stream per
/// gizmo and a decision about how deep, and nothing has asked for it.
///
/// Writes arrive in bursts, so the run is debounced: copying ten files in is
/// one run, not ten. A run still going when the next burst lands is not
/// stacked, as with every other repeating trigger.
@MainActor
final class GizmoPathTrigger {
    private let platform: GizmoPlatform
    /// Installed, placed and enabled, by manifest id; the app decides.
    private let placed: (String) -> Bool
    private let debounce: TimeInterval
    private var models: [String: GizmoSurfaceModel] = [:]
    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var pending: [String: Task<Void, Never>] = [:]

    /// The operation input a change fills; the surface draws no field for it
    /// (`GizmoSurfaceModel.uncoveredInputs`). The script is told the folder
    /// rather than repeating it, so the manifest stays the one place it is
    /// written; what changed inside it the script works out for itself, from
    /// its own state, the way the clipboard history does.
    nonisolated static let filledInputs: Set<String> = ["path"]

    init(platform: GizmoPlatform, debounce: TimeInterval = 1, placed: @escaping (String) -> Bool) {
        self.platform = platform
        self.debounce = debounce
        self.placed = placed
    }

    /// The gizmos currently watching, for tests and for saying so.
    var gizmoIDs: [String] { models.keys.sorted() }

    /// `~/Downloads` is what a person writes and what a manifest holds; a
    /// descriptor needs the real one.
    static func resolve(_ path: String) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }

    /// Whether this copy could watch it: the folder has to be there, and be a
    /// folder. Read at staging, so an agent hears it while it is still
    /// building rather than never (a watcher that quietly watches nothing is
    /// the half-a-gizmo the catalog exists to refuse).
    static func unwatchableReason(_ path: String) -> String? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolve(path).path, isDirectory: &isDirectory) else {
            return "there is no \(path) on this Mac"
        }
        return isDirectory.boolValue ? nil : "\(path) is a file, and a watch is on a folder"
    }

    func refresh() {
        var next: [String: GizmoSurfaceModel] = [:]
        for package in platform.packages.packages {
            let manifest = package.manifest
            guard let path = manifest.lifecycle?.watch?.path, manifest.lifecycle?.onPathChange != nil,
                  placed(manifest.id), Self.unwatchableReason(path) == nil else { continue }
            if let existing = models[manifest.id], existing.manifest == manifest {
                next[manifest.id] = existing
            } else {
                next[manifest.id] = GizmoSurfaceModel(platform: platform, manifest: manifest)
                watch(manifest.id, path: path)
            }
        }
        for id in models.keys where next[id] == nil { unwatch(id) }
        models = next
    }

    func stop() {
        for id in sources.keys { unwatch(id) }
    }

    private func unwatch(_ id: String) {
        sources.removeValue(forKey: id)?.cancel()
        pending.removeValue(forKey: id)?.cancel()
    }

    private func watch(_ id: String, path: String) {
        unwatch(id)
        let descriptor = open(Self.resolve(path).path, O_EVTONLY)
        guard descriptor >= 0 else {
            GizmateLog.library.error("watch: \(id, privacy: .public) could not open its folder")
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in self?.changed(id) }
        }
        // The descriptor is the source's once it is running, and closing it
        // anywhere else is how a watcher ends up firing on another file.
        source.setCancelHandler { close(descriptor) }
        source.resume()
        sources[id] = source
    }

    /// Debounced: ten files copied in at once is one run.
    private func changed(_ id: String) {
        pending[id]?.cancel()
        pending[id] = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: UInt64(self.debounce * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self.pending[id] = nil
            self.run(id)
        }
    }

    func run(_ id: String) {
        guard let model = models[id], !model.isRunning,
              let operation = model.manifest.lifecycle?.onPathChange,
              let path = model.manifest.lifecycle?.watch?.path else { return }
        let declared = model.manifest.operation(id: operation)?.inputs.contains { $0.name == "path" } ?? false
        let bound: [String: GizmoInputBindingV2] = declared ? ["path": .inline(.string(Self.resolve(path).path))] : [:]
        model.run(operation, bound: bound, mayRequestPermission: false, lifecycle: true)
    }
}
