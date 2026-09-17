import Foundation
import GizmateToolAgentCore

/// Runs a placed resident's `lifecycle.onTimerEnd` operation once when the
/// countdown its timer view binds reaches its instant, whether or not the
/// panel is showing.
///
/// tester1 round 18, request 5: "count down to the next top of the hour"
/// was a python tick every 30 seconds rewriting a badge, since the timer
/// only counted up and nothing fired at zero. One clock for every resident
/// with a countdown, ticking once a second as `GizmoIntervalTrigger` does,
/// reading the instant off the resident's state each tick, so a run that
/// writes a new instant arms it again with no call to make. Fires once per
/// instant: the one state holds when it passes, or already past when first
/// seen. That second case used to be skipped as "over before anyone
/// counted", and a countdown to the top of the hour that re-armed itself
/// in this trigger stopped at 0:00 after any restart across the hour, until
/// the panel opened and onMount ran (tester1 round 19 N4). Now Gizmate
/// starting after the end, or an app placed with a stale one, runs it at
/// once, so the operation writes the next instant and the countdown goes on.
@MainActor
final class GizmoTimerEndTrigger {
    private let platform: GizmoPlatform
    /// Installed, placed and enabled, by manifest id; the app decides.
    private let placed: (String) -> Bool
    private let tickInterval: TimeInterval
    /// By gizmo id, rebuilt when the installed manifest changes.
    private var models: [String: GizmoSurfaceModel] = [:]
    /// The last instant that ran, by gizmo id: the same instant written
    /// again, or still there after it ran, is the same instant.
    private var spent: [String: Double] = [:]
    private var timer: Timer?

    init(platform: GizmoPlatform, tickInterval: TimeInterval = 1, placed: @escaping (String) -> Bool) {
        self.platform = platform
        self.tickInterval = tickInterval
        self.placed = placed
    }

    /// The gizmos currently counting down, for tests and for saying so.
    var gizmoIDs: [String] { models.keys.sorted() }

    var isTicking: Bool { timer != nil }

    /// Recomputes who counts down. Called when the library or the workspace
    /// changes; with nobody counting, no timer runs at all.
    func refresh() {
        var next: [String: GizmoSurfaceModel] = [:]
        for package in platform.packages.packages {
            let manifest = package.manifest
            guard manifest.lifecycle?.onTimerEnd != nil, GizmoComponentCatalog.countdownBinding(manifest) != nil, placed(manifest.id) else { continue }
            if let existing = models[manifest.id], existing.manifest == manifest {
                next[manifest.id] = existing
            } else {
                next[manifest.id] = GizmoSurfaceModel(platform: platform, manifest: manifest)
            }
        }
        models = next
        spent = spent.filter { models[$0.key] != nil }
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

    /// The instant a resident counts down to now, off the state its runs
    /// read and write.
    private func instant(of model: GizmoSurfaceModel) -> Double? {
        guard let binding = GizmoComponentCatalog.countdownBinding(model.manifest), let state = model.state?.value else { return nil }
        return KitTimer.instant(from: GizmoValuePath.read(state, path: binding.path))
    }

    private func tick() {
        let now = Date().timeIntervalSince1970
        for (id, model) in models {
            // An instant ahead waits for its tick; one at or past now ends
            // now, whether it went by since the last tick or before this
            // clock first saw it.
            guard let instant = instant(of: model), spent[id] != instant, instant <= now,
                  !model.isRunning, let operation = model.manifest.lifecycle?.onTimerEnd else { continue }
            spent[id] = instant
            model.run(operation, mayRequestPermission: false, lifecycle: true)
        }
    }
}
