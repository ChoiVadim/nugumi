import Foundation
import GizmateToolAgentCore

/// Runs a placed resident's `lifecycle.onSchedule` operation at the time of
/// day it names, on the days it names.
///
/// `onInterval` answers "every n seconds" and could be made to answer "every
/// morning" only by a script that wakes every minute to look at the clock and
/// does nothing 1,439 times out of 1,440. "Every weekday at nine" is what
/// people actually ask for, so it is two fields rather than an arithmetic
/// exercise: a time and a set of days, read in the Mac's own time zone so the
/// schedule follows the person rather than a fixed offset.
///
/// One clock for every resident, as with the interval and the countdown. It
/// ticks slowly, because the schedule is minute-granular and the only cost of
/// a slow tick is how late the run starts.
///
/// Nothing runs while the Mac is asleep or Gizmate is closed, and pretending
/// otherwise would need a launch agent this app does not install. So a time
/// that passed while it was off is run once at the next launch, not once per
/// day missed: what the person wanted was the thing done, not a queue of it.
/// That is why the last run is on disk rather than in memory, unlike the
/// countdown's: in memory, every launch after nine would be nine again.
@MainActor
final class GizmoScheduleTrigger {
    private let platform: GizmoPlatform
    /// Installed, placed and enabled, by manifest id; the app decides.
    private let placed: (String) -> Bool
    private let tickInterval: TimeInterval
    private let calendar: Calendar
    private let file: URL
    /// By gizmo id, rebuilt when the installed manifest changes.
    private var models: [String: GizmoSurfaceModel] = [:]
    /// The scheduled instant each gizmo last ran at, as seconds since 1970.
    private var lastRun: [String: Double] = [:]
    private var timer: Timer?

    init(platform: GizmoPlatform, tickInterval: TimeInterval = 20,
         calendar: Calendar = .autoupdatingCurrent, placed: @escaping (String) -> Bool) {
        self.platform = platform
        self.tickInterval = tickInterval
        self.calendar = calendar
        self.placed = placed
        self.file = platform.root.appendingPathComponent("Schedules.json")
        self.lastRun = (try? GizmoDisk.read([String: Double].self, from: file)) ?? [:]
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
            guard let schedule = manifest.lifecycle?.schedule, schedule.timeOfDay != nil,
                  manifest.lifecycle?.onSchedule != nil, placed(manifest.id) else { continue }
            if let existing = models[manifest.id], existing.manifest == manifest {
                next[manifest.id] = existing
            } else {
                next[manifest.id] = GizmoSurfaceModel(platform: platform, manifest: manifest)
                // A gizmo installed at ten past nine does not run this
                // morning's nine: it was not here for it. Only a gizmo that
                // has kept time before can be behind.
                if lastRun[manifest.id] == nil { lastRun[manifest.id] = now.timeIntervalSince1970 }
            }
        }
        models = next
        lastRun = lastRun.filter { models[$0.key] != nil }
        persist()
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

    func tick(now: Date = Date()) {
        for (id, model) in models {
            guard !model.isRunning,
                  let operation = model.manifest.lifecycle?.onSchedule,
                  let schedule = model.manifest.lifecycle?.schedule,
                  let due = Self.mostRecentDue(schedule, at: now, calendar: calendar),
                  (lastRun[id] ?? 0) < due.timeIntervalSince1970 else { continue }
            lastRun[id] = due.timeIntervalSince1970
            persist()
            model.run(operation, mayRequestPermission: false, lifecycle: true)
        }
    }

    private func persist() {
        try? GizmoDisk.write(lastRun, to: file)
    }

    /// The latest instant this schedule named that is not in the future, or
    /// nil when it has named none in the past week.
    ///
    /// Written as "the most recent one" rather than "did it happen since the
    /// last tick" on purpose: the second reading is the one that loses a run
    /// whenever the Mac sleeps through it, and sleeping through it is the
    /// ordinary case for a schedule set in the morning.
    static func mostRecentDue(_ schedule: GizmoScheduleV2, at now: Date, calendar: Calendar) -> Date? {
        guard let time = schedule.timeOfDay else { return nil }
        let allowed = Set(schedule.days)
        for back in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: now),
                  let candidate = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day),
                  candidate <= now else { continue }
            guard allowed.isEmpty || allowed.contains(weekday(of: candidate, calendar: calendar)) else { continue }
            return candidate
        }
        return nil
    }

    /// Calendar counts from Sunday; the protocol counts from Monday, because
    /// that is how "every weekday" reads.
    static func weekday(of date: Date, calendar: Calendar) -> GizmoWeekdayV2 {
        let order: [GizmoWeekdayV2] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
        return order[(calendar.component(.weekday, from: date) - 1 + order.count) % order.count]
    }
}
