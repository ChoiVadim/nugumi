import Foundation
import GizmateToolAgentCore

/// Fills a placed resident's badge when it is placed and when Gizmate
/// starts: its `lifecycle.onMount` operation runs once then, shown or not,
/// or its `onInterval` operation when it declares no onMount.
///
/// tester1 round 18 D5: a resident's badge was blank from placement until
/// its first interval (30 seconds for a countdown, a minute for the
/// battery), since onMount ran only when the panel opened and the interval
/// trigger's first run came one interval after placement. A badge is the
/// one value an edge shows without opening, so the run that fills it is
/// owed the moment the tab appears. One run per placement of one manifest:
/// a resident placed, unplaced and placed again fills again, and an
/// activated revision fills as a new placement. As every trigger's run, it
/// takes the path a shown panel's lifecycle takes, through a
/// `GizmoSurfaceModel`, with `mayRequestPermission: false` (a run nobody is
/// watching never raises a card) and `lifecycle: true` (it leaves no
/// artifact behind).
@MainActor
final class GizmoMountTrigger {
    private let platform: GizmoPlatform
    /// Installed, placed and enabled, by manifest id; the app decides.
    private let placed: (String) -> Bool
    /// By gizmo id, the model that ran for the manifest it holds; dropped
    /// when unplaced, replaced when the manifest changes.
    private var models: [String: GizmoSurfaceModel] = [:]

    init(platform: GizmoPlatform, placed: @escaping (String) -> Bool) {
        self.platform = platform
        self.placed = placed
    }

    /// The gizmos filled so far and still placed, for tests and for saying so.
    var gizmoIDs: [String] { models.keys.sorted() }

    /// The operation that fills a resident's badge at placement: onMount,
    /// or onInterval when there is none. Nil for a resident with no badge,
    /// or with a badge nothing runs for (a state-only app is filled by the
    /// person or an agent).
    static func operation(filling manifest: GizmoManifestV2) -> String? {
        guard manifest.badge != nil else { return nil }
        return manifest.lifecycle?.onMount ?? manifest.lifecycle?.onInterval
    }

    /// Recomputes who is placed and runs the fill for each newcomer. Called
    /// when the library or the workspace changes.
    func refresh() {
        var next: [String: GizmoSurfaceModel] = [:]
        for package in platform.packages.packages {
            let manifest = package.manifest
            guard let operation = Self.operation(filling: manifest), placed(manifest.id) else { continue }
            if let existing = models[manifest.id], existing.manifest == manifest {
                next[manifest.id] = existing
            } else {
                let model = GizmoSurfaceModel(platform: platform, manifest: manifest)
                next[manifest.id] = model
                model.run(operation, mayRequestPermission: false, lifecycle: true)
            }
        }
        models = next
    }
}
