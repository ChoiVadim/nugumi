import Foundation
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
/// once already, by a run from its edge or by a harness's call. A change that
/// arrives during a run coalesces into one more run after it, which reads the
/// clipboard as it is then.
@MainActor
final class GizmoClipboardTrigger {
    private let platform: GizmoPlatform
    private let watcher: ClipboardWatcher
    /// Installed, placed and enabled, by manifest id; the app decides.
    private let placed: (String) -> Bool
    /// By gizmo id, rebuilt when the installed manifest changes.
    private var models: [String: GizmoSurfaceModel] = [:]
    private var queued: Set<String> = []

    init(platform: GizmoPlatform, watcher: ClipboardWatcher, placed: @escaping (String) -> Bool) {
        self.platform = platform
        self.watcher = watcher
        self.placed = placed
        watcher.onChange = { [weak self] in self?.clipboardDidChange() }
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
        if models.isEmpty { watcher.stop() } else { watcher.start() }
    }

    func clipboardDidChange() {
        for (id, model) in models {
            guard let operation = model.manifest.lifecycle?.onClipboardChange else { continue }
            guard model.isRunning else {
                model.run(operation, mayRequestPermission: false)
                continue
            }
            // One more run after this one, however many changes arrive meanwhile.
            guard !queued.contains(id) else { continue }
            queued.insert(id)
            Task { @MainActor [weak self, weak model] in
                await model?.waitForIdle()
                guard let self, self.queued.remove(id) != nil, let model, self.models[id] === model else { return }
                model.run(operation, mayRequestPermission: false)
            }
        }
    }
}
