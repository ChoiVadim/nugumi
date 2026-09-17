import Foundation
import GizmateToolAgentCore

/// Runs a placed resident's `lifecycle.onInterval` operation every
/// `intervalSeconds`, whether or not its panel is showing.
///
/// `onRefresh` runs while a panel is shown, which is right for a reading
/// and wrong for a clock: a pomodoro could not end on its own, and "refresh
/// every minute" only ran while somebody looked (tester1 round 6, N1). One
/// timer for every resident, ticking once a second and running whichever
/// is due, so a hundred residents are not a hundred timers. Each run takes
/// the path a shown panel's lifecycle takes, through a `GizmoSurfaceModel`,
/// with `mayRequestPermission: false`: a run nobody is watching never
/// raises a card. A run still going at its next due time is not stacked;
/// the next starts at the first tick after it ends.
@MainActor
final class GizmoIntervalTrigger {
    private let platform: GizmoPlatform
    /// Installed, placed and enabled, by manifest id; the app decides.
    private let placed: (String) -> Bool
    private let tickInterval: TimeInterval
    /// By gizmo id, rebuilt when the installed manifest changes.
    private var models: [String: GizmoSurfaceModel] = [:]
    private var due: [String: Date] = [:]
    private var timer: Timer?

    init(platform: GizmoPlatform, tickInterval: TimeInterval = 1, placed: @escaping (String) -> Bool) {
        self.platform = platform
        self.tickInterval = tickInterval
        self.placed = placed
    }

    /// The gizmos currently keeping time, for tests and for saying so.
    var gizmoIDs: [String] { models.keys.sorted() }

    var isTicking: Bool { timer != nil }

    /// Recomputes who keeps time. Called when the library or the workspace
    /// changes; with nobody listening, no timer runs at all.
    func refresh() {
        var next: [String: GizmoSurfaceModel] = [:]
        let now = Date()
        for package in platform.packages.packages {
            let manifest = package.manifest
            guard let interval = manifest.lifecycle?.intervalSeconds, manifest.lifecycle?.onInterval != nil, placed(manifest.id) else { continue }
            if let existing = models[manifest.id], existing.manifest == manifest {
                next[manifest.id] = existing
            } else {
                next[manifest.id] = GizmoSurfaceModel(platform: platform, manifest: manifest)
                due[manifest.id] = now.addingTimeInterval(interval)
            }
        }
        models = next
        due = due.filter { models[$0.key] != nil }
        if models.isEmpty { stop() } else { start() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        // `.common`, so a menu or a scroll does not pause the clock.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let now = Date()
        for (id, model) in models {
            guard let when = due[id], when <= now, !model.isRunning,
                  let operation = model.manifest.lifecycle?.onInterval,
                  let interval = model.manifest.lifecycle?.intervalSeconds else { continue }
            due[id] = now.addingTimeInterval(interval)
            model.run(operation, mayRequestPermission: false, lifecycle: true)
        }
    }
}
