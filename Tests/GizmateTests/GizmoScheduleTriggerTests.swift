import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// "Every weekday at nine" had no shape in the model. The nearest thing was
/// an onInterval of 60 whose script read the clock and did nothing 1,439
/// times out of 1,440, and whose every one of those wakeups was a real run
/// through uv. onSchedule is a time of day and a set of days.
@MainActor
final class GizmoScheduleTriggerTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-schedule-\(UUID().uuidString)"))
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    private func at(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)!
    }

    private func briefing(id: String = "user.briefing", at time: String = "09:00",
                          days: [GizmoWeekdayV2] = []) -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: "Briefing", origin: .user, experience: .app,
              operations: [.init(id: "brief", execution: .init(runtime: .python, entry: "main.py"))],
              views: [.init(id: "main", component: "text")],
              lifecycle: .init(onSchedule: "brief", schedule: .init(at: time, days: days)),
              state: .init(defaultValue: .object(["text": .string("")])))
    }

    private func install(_ manifest: GizmoManifestV2, in platform: GizmoPlatform) throws {
        let draft = try platform.packages.stage(manifest, files: ["main.py": Data("print('brief')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        platform.approvedPackageCapabilities = { _ in ["execution.trusted-local"] }
        platform.authorizePackage = { _, _ in XCTFail("a run nobody is watching must not raise a card"); return false }
    }

    // 2026-09-17 is a Thursday; 09-19 a Saturday, 09-21 a Monday.
    func testTheDueInstantIsTheLatestOneThatHasPassed() {
        let everyDay = GizmoScheduleV2(at: "09:00")
        XCTAssertEqual(GizmoScheduleTrigger.mostRecentDue(everyDay, at: at("2026-09-17T10:30:00+09:00"), calendar: calendar),
                       at("2026-09-17T09:00:00+09:00"), "this morning's, once it has passed")
        XCTAssertEqual(GizmoScheduleTrigger.mostRecentDue(everyDay, at: at("2026-09-17T08:30:00+09:00"), calendar: calendar),
                       at("2026-09-16T09:00:00+09:00"), "before it, yesterday's")
        XCTAssertEqual(GizmoScheduleTrigger.mostRecentDue(everyDay, at: at("2026-09-17T09:00:00+09:00"), calendar: calendar),
                       at("2026-09-17T09:00:00+09:00"), "the minute itself counts as passed")

        let weekdays = GizmoScheduleV2(at: "09:00", days: [.monday, .tuesday, .wednesday, .thursday, .friday])
        XCTAssertEqual(GizmoScheduleTrigger.mostRecentDue(weekdays, at: at("2026-09-20T12:00:00+09:00"), calendar: calendar),
                       at("2026-09-18T09:00:00+09:00"), "on a Sunday, the last one was Friday")
        XCTAssertEqual(GizmoScheduleTrigger.mostRecentDue(weekdays, at: at("2026-09-21T09:30:00+09:00"), calendar: calendar),
                       at("2026-09-21T09:00:00+09:00"), "Monday is one of its days")
        XCTAssertNil(GizmoScheduleTrigger.mostRecentDue(GizmoScheduleV2(at: "9am"), at: at("2026-09-17T10:00:00+09:00"), calendar: calendar),
                     "a time the clock cannot read is no time at all")
    }

    func testTheWeekIsCountedFromMondayWhateverTheCalendarDoes() {
        XCTAssertEqual(GizmoScheduleTrigger.weekday(of: at("2026-09-17T09:00:00+09:00"), calendar: calendar), .thursday)
        XCTAssertEqual(GizmoScheduleTrigger.weekday(of: at("2026-09-20T09:00:00+09:00"), calendar: calendar), .sunday)
        XCTAssertEqual(GizmoScheduleTrigger.weekday(of: at("2026-09-21T09:00:00+09:00"), calendar: calendar), .monday)
    }

    /// The reason the last run is on disk: in memory, every launch after nine
    /// would be nine again.
    func testAMissedTimeRunsOnceAndARestartDoesNotRunItAgain() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try install(briefing(), in: platform)
        var runs = 0
        platform.pythonExecutor = { _ in runs += 1; return .init(outputs: [:]) }

        let trigger = GizmoScheduleTrigger(platform: platform, tickInterval: 3600, calendar: calendar) { _ in true }
        trigger.refresh()
        XCTAssertEqual(trigger.gizmoIDs, ["user.briefing"])
        XCTAssertTrue(trigger.isTicking)

        // It has kept time before: last run was three days ago.
        try GizmoDisk.write(["user.briefing": at("2026-09-14T09:00:00+09:00").timeIntervalSince1970],
                            to: directory.appendingPathComponent("Schedules.json"))
        let restarted = GizmoScheduleTrigger(platform: platform, tickInterval: 3600, calendar: calendar) { _ in true }
        restarted.refresh()
        restarted.tick(now: at("2026-09-17T10:00:00+09:00"))
        try await waitUntil(timeout: 2) { runs >= 1 }
        XCTAssertEqual(runs, 1, "three days missed is one run, not three")

        restarted.tick(now: at("2026-09-17T10:05:00+09:00"))
        restarted.tick(now: at("2026-09-17T23:59:00+09:00"))
        XCTAssertEqual(runs, 1, "the same morning does not come round again")

        let afterRestart = GizmoScheduleTrigger(platform: platform, tickInterval: 3600, calendar: calendar) { _ in true }
        afterRestart.refresh()
        afterRestart.tick(now: at("2026-09-17T11:00:00+09:00"))
        XCTAssertEqual(runs, 1, "a launch after nine is not nine again")

        afterRestart.tick(now: at("2026-09-18T09:30:00+09:00"))
        try await waitUntil(timeout: 2) { runs >= 2 }
        XCTAssertEqual(runs, 2, "tomorrow is tomorrow")
    }

    /// A gizmo installed at ten past nine was not here for nine.
    func testAGizmoPlacedAfterItsTimeDoesNotRunThatSameDay() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try install(briefing(), in: platform)
        var runs = 0
        platform.pythonExecutor = { _ in runs += 1; return .init(outputs: [:]) }
        let trigger = GizmoScheduleTrigger(platform: platform, tickInterval: 3600, calendar: calendar) { _ in true }
        trigger.refresh()
        trigger.tick(now: Date())
        trigger.tick(now: Date().addingTimeInterval(60))
        XCTAssertEqual(runs, 0)
    }

    func testNothingKeepsTimeForAGizmoNobodyPlaced() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try install(briefing(), in: platform)
        let trigger = GizmoScheduleTrigger(platform: platform, tickInterval: 3600, calendar: calendar) { _ in false }
        trigger.refresh()
        XCTAssertEqual(trigger.gizmoIDs, [])
        XCTAssertFalse(trigger.isTicking, "with nobody listening, no clock runs at all")
    }

    func testStagingRefusesAScheduleNothingCouldKeep() {
        XCTAssertNoThrow(try briefing().validate())
        XCTAssertNoThrow(try briefing(at: "17:30", days: [.monday, .friday]).validate())

        var noSchedule = briefing()
        noSchedule.lifecycle = .init(onSchedule: "brief")
        XCTAssertThrowsError(try noSchedule.validate()) { error in
            XCTAssertTrue("\(error)".contains("onSchedule and schedule go together"), "\(error)")
        }
        for bad in ["9am", "09.00", "24:00", "9:00", "09:60", ""] {
            XCTAssertThrowsError(try briefing(at: bad).validate(), "\(bad) is not a time") { error in
                XCTAssertTrue("\(error)".contains("HH:MM on a 24 hour clock"), "\(error)")
            }
        }
        XCTAssertThrowsError(try briefing(days: [.monday, .monday]).validate()) { error in
            XCTAssertTrue("\(error)".contains("names the same day twice"), "\(error)")
        }
        var unknown = briefing()
        unknown.lifecycle = .init(onSchedule: "nothing", schedule: .init(at: "09:00"))
        XCTAssertThrowsError(try unknown.validate())
    }

    /// Every rule that walks the triggers walks this one, because the list is
    /// one list: a schedule cannot ask the person anything, since nobody is
    /// there at nine in the morning.
    func testAScheduledOperationCannotAskThePersonAnything() {
        var asking = briefing()
        asking.operations = [.init(id: "brief", inputs: [.init(name: "topic", type: .text, acquisition: ["ask"])],
                                   execution: .init(runtime: .python, entry: "main.py"))]
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(asking)) { error in
            XCTAssertTrue(error.localizedDescription.contains("at the time of day it names"), error.localizedDescription)
        }
        XCTAssertEqual(GizmoComponentCatalog.lifecycleTriggerMoments["onSchedule"],
                       "at the time of day it names, shown or not, with nobody there to answer")
        XCTAssertTrue(GizmoLifecycleV2.repeatingNames.contains("onSchedule"), "it runs again and again with nobody there")
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { XCTFail("timed out"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
