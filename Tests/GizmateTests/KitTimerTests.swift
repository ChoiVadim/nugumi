import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 15, request 6: a stopwatch on an edge ran a python script
/// every second while open, at whole seconds, because no view could count.
/// The kit's timer counts on the screen from two state keys.
@MainActor
final class KitTimerTests: XCTestCase {
    func testTheReadoutCountsFromTheStartInstantPlusWhatWasCountedBefore() {
        XCTAssertEqual(KitTimer.total(at: 1_000, startedAt: nil, elapsed: 0), 0, "never started")
        XCTAssertEqual(KitTimer.total(at: 1_000, startedAt: nil, elapsed: 3.4), 3.4, "stopped: the reading is what was counted")
        XCTAssertEqual(KitTimer.total(at: 1_000, startedAt: 997, elapsed: 0), 3, "running: since the start")
        XCTAssertEqual(KitTimer.total(at: 1_000, startedAt: 998, elapsed: 3.4), 5.4, accuracy: 0.0001, "restarted: both")
        XCTAssertEqual(KitTimer.total(at: 1_000, startedAt: 1_010, elapsed: 2), 2, "a start in the future counts nothing yet")
        XCTAssertEqual(KitTimer.total(at: 1_000, startedAt: .nan, elapsed: .infinity), 0, "garbage reads as zero, not as a crash")
    }

    func testTheReadoutIsMinutesSecondsAndTenthsThenHours() {
        XCTAssertEqual(KitTimer.readout(0), "0:00.0")
        XCTAssertEqual(KitTimer.readout(3.46), "0:03.4", "truncated, never rounded up to a second that has not passed")
        XCTAssertEqual(KitTimer.readout(59.96), "0:59.9")
        XCTAssertEqual(KitTimer.readout(65), "1:05.0")
        XCTAssertEqual(KitTimer.readout(727.3), "12:07.3")
        XCTAssertEqual(KitTimer.readout(3600), "1:00:00.0")
        XCTAssertEqual(KitTimer.readout(3723.9), "1:02:03.9")
        XCTAssertEqual(KitTimer.readout(-5), "0:00.0")
    }

    /// tester1 round 16 N10: a timer with no bindings staged, and so did one
    /// whose startedAt defaulted to the string "now"; neither could count,
    /// and the default that shows it is known at staging.
    func testStagingRefusesATimerThatCannotCount() {
        func stopwatch(bindings: [String: GizmoViewBindingV2], startedAt: GizmoValueV2 = .null, elapsed: GizmoValueV2 = .number(0)) -> GizmoManifestV2 {
            .init(id: "user.stopwatch", revision: "1", name: "Stopwatch", origin: .user, experience: .app,
                  operations: [.init(id: "start", execution: .init(runtime: .python, entry: "main.py"))],
                  views: [.init(id: "clock", component: "timer", bindings: bindings)],
                  state: .init(defaultValue: .object(["startedAt": startedAt, "elapsed": elapsed])))
        }
        let bound: [String: GizmoViewBindingV2] = ["startedAt": .init(source: .state, path: ["startedAt"]), "elapsed": .init(source: .state, path: ["elapsed"])]
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(stopwatch(bindings: bound)))
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(stopwatch(bindings: bound, startedAt: .number(1_758_000_000))), "born running")
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(stopwatch(bindings: ["startedAt": bound["startedAt"]!])), "elapsed is optional")
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(stopwatch(bindings: [:]))) { error in
            XCTAssertEqual(error.localizedDescription, "view \"clock\" (timer) binds neither startedAt nor until, so nothing can start it: the readout counts up from the instant startedAt holds, or down to the one until holds. Bind startedAt to a state key ({\"source\": \"state\", \"path\": [\"startedAt\"]}) that the start button's operation sets to time.time() and the stop button's sets back to null, and elapsed to the key holding the seconds counted before it; or bind until to a state key holding the instant a countdown ends (seconds since 1970 or an ISO 8601 date), then call gizmos_stage again.")
        }
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(stopwatch(bindings: bound, startedAt: .string("now")))) { error in
            XCTAssertEqual(error.localizedDescription, "view \"clock\" (timer) binds startedAt to state key startedAt, whose default is \"now\", a string; the readout counts only while startedAt is a number (seconds since 1970, python's time.time()) and shows elapsed only as one. Default it to null (stopped) or a number and have the operation that starts the timer write the number there, then call gizmos_stage again.")
        }
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(stopwatch(bindings: bound, elapsed: .string("0")))) { error in
            XCTAssertEqual(error.localizedDescription, "view \"clock\" (timer) binds elapsed to state key elapsed, whose default is \"0\", a string; the readout counts only while startedAt is a number (seconds since 1970, python's time.time()) and shows elapsed only as one. Default it to a number and have the operation that starts the timer write the number there, then call gizmos_stage again.")
        }
    }

    /// The component is in the catalog with the two keys the readout reads,
    /// and the kit rule and the guide name it; the parity test holds the
    /// renderer to it.
    func testTheCatalogOffersTheTimerAndSaysWhatItBindsTo() throws {
        let timer = try XCTUnwrap(GizmoComponentCatalog.components.first { $0.id == "timer" })
        XCTAssertEqual(timer.bindings, ["title", "startedAt", "elapsed", "until"])
        XCTAssertEqual(timer.events, [])
        XCTAssertEqual(timer.config, [:], "no styling")
        XCTAssertTrue(timer.summary.contains("seconds since 1970"), timer.summary)
        XCTAssertTrue(timer.summary.contains("no run per tick"), timer.summary)
        XCTAssertTrue(timer.summary.contains("or down to until, the state key holding the instant a countdown ends, as seconds since 1970 or an ISO 8601 date"), timer.summary)
        XCTAssertTrue(timer.summary.contains("lifecycle onTimerEnd runs its operation once at that instant, shown or not"), timer.summary)
        XCTAssertTrue(timer.summary.contains("Bind badge to the key until binds and the edge tab counts down too (m:ss)"), timer.summary)
        XCTAssertTrue(GizmoComponentCatalog.kitRule.contains("timer for time counted on the screen from an instant in state, up from startedAt or down to until, with no run per tick"))
        XCTAssertEqual(KitComponent(rawValue: "timer"), .timer)
        // A stopwatch app stages: two state keys, three buttons, one readout.
        let manifest = GizmoManifestV2(id: "user.stopwatch", revision: "1", name: "Stopwatch", origin: .user, experience: .app,
            operations: ["start", "stop", "reset"].map { .init(id: $0, execution: .init(runtime: .python, entry: "main.py")) },
            views: [.init(id: "readout", component: "timer", bindings: ["startedAt": .init(source: .state, path: ["startedAt"]), "elapsed": .init(source: .state, path: ["elapsed"])]),
                    .init(id: "start", component: "button", actions: [.init(id: "start", event: "click", operation: "start")], config: ["label": .string("Start")])],
            state: .init(defaultValue: .object(["startedAt": .null, "elapsed": .number(0)])))
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest))
        XCTAssertNoThrow(try manifest.validate())
        // The stopped state's null becomes a number when it starts, and back.
        XCTAssertNoThrow(try GizmoStateStore.validate(.object(["startedAt": .number(1_758_000_000.5), "elapsed": .number(0)]), like: manifest.state!.defaultValue))
        XCTAssertNoThrow(try GizmoStateStore.validate(.object(["startedAt": .null, "elapsed": .number(3.4)]), like: manifest.state!.defaultValue))
    }

    // MARK: - Countdown (tester1 round 18, request 5)

    /// "Count down to the next top of the hour" was a python tick every 30
    /// seconds rewriting a badge, because the timer only counted up.
    func testTheReadoutCountsDownToTheInstantAndStopsAtZero() {
        XCTAssertEqual(KitTimer.remaining(at: 1_000, until: 1_045.5), 45.5)
        XCTAssertEqual(KitTimer.remaining(at: 1_050, until: 1_045), 0, "over: zero, never negative")
        XCTAssertEqual(KitTimer.remaining(at: 1_000, until: .nan), 0)
        XCTAssertEqual(KitTimer.readout(KitTimer.remaining(at: 1_000, until: 3_759.96)), "45:59.9")
    }

    func testAnInstantInStateIsSecondsSince1970OrAnISODate() throws {
        XCTAssertEqual(KitTimer.instant(from: .number(1_789_599_600)), 1_789_599_600)
        XCTAssertEqual(KitTimer.instant(from: .string("2026-09-17T08:00:00+09:00")), 1_789_599_600, "python's isoformat() with a zone")
        XCTAssertEqual(KitTimer.instant(from: .string("2026-09-16T23:00:00Z")), 1_789_599_600)
        XCTAssertEqual(KitTimer.instant(from: .string("2026-09-16T23:00:00.250Z")), 1_789_599_600.25, "fractional seconds, as isoformat() writes them")
        XCTAssertEqual(KitTimer.instant(from: .string(" 2026-09-16T23:00:00Z\n")), 1_789_599_600, "trimmed")
        let local = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 9, day: 17, hour: 8)))
        XCTAssertEqual(KitTimer.instant(from: .string("2026-09-17T08:00:00")), local.timeIntervalSince1970, "no offset: the Mac's time zone")
        XCTAssertEqual(KitTimer.instant(from: .string("2026-09-17T08:00:00.5")), local.timeIntervalSince1970 + 0.5)
        for none: GizmoValueV2? in [nil, .null, .string(""), .string("now"), .string("tomorrow at 8"), .bool(true), .number(.infinity), .object([:])] {
            XCTAssertNil(KitTimer.instant(from: none), "\(String(describing: none))")
        }
    }

    /// Ten entries a second until the instant, then no more: an ended
    /// countdown redraws only with state.
    func testTheCountdownScheduleRunsOutAtTheInstant() {
        let start = Date(timeIntervalSince1970: 1_000)
        let schedule = KitCountdownSchedule(end: Date(timeIntervalSince1970: 1_000.35), interval: 0.1)
        let entries = Array(schedule.entries(from: start, mode: .normal)).map { $0.timeIntervalSince1970 }
        XCTAssertEqual(entries.count, 5)
        XCTAssertEqual(entries.first, 1_000)
        XCTAssertEqual(try XCTUnwrap(entries.last), 1_000.35, accuracy: 0.000_001, "the last entry is the instant itself, which draws 0:00.0")
        XCTAssertEqual(entries[1], 1_000.1, accuracy: 0.000_001)
        XCTAssertEqual(Array(schedule.entries(from: Date(timeIntervalSince1970: 2_000), mode: .normal)).count, 1, "already over: one draw")
        XCTAssertEqual(Array(KitCountdownSchedule(end: Date(timeIntervalSince1970: 1_003), interval: 0.1).entries(from: start, mode: .lowFrequency)).count, 4, "a second apart when the view is low-frequency")
    }

    /// A countdown binds until instead of startedAt, and its default must be
    /// an instant or null; onTimerEnd needs a timer that counts down.
    func testStagingTakesACountdownAndHoldsUntilToAnInstant() {
        func countdown(until: GizmoValueV2 = .null, lifecycle: GizmoLifecycleV2? = nil, views: [GizmoViewV2]? = nil) -> GizmoManifestV2 {
            .init(id: "user.top-of-hour", revision: "1", name: "Top of the hour", origin: .user, experience: .app,
                  operations: [.init(id: "next", execution: .init(runtime: .python, entry: "main.py"))],
                  views: views ?? [.init(id: "clock", component: "timer", bindings: ["until": .init(source: .state, path: ["until"])])],
                  lifecycle: lifecycle,
                  state: .init(defaultValue: .object(["until": until])))
        }
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(countdown()))
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(countdown(until: .number(1_789_599_600))), "born counting")
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(countdown(until: .string("2026-09-17T08:00:00+09:00"))))
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(countdown(until: .string("top of the hour")))) { error in
            XCTAssertEqual(error.localizedDescription, "view \"clock\" (timer) binds until to state key until, whose default is \"top of the hour\", a string; the readout counts down only while until holds an instant, seconds since 1970 (python's time.time()) or an ISO 8601 date (2026-09-17T08:00:00+09:00). Default it to null (no countdown) or an instant and have the operation that starts the countdown write its end there, then call gizmos_stage again.")
        }
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(countdown(lifecycle: .init(onTimerEnd: "next"))))
        XCTAssertNoThrow(try countdown(lifecycle: .init(onTimerEnd: "next")).validate())
        XCTAssertThrowsError(try countdown(lifecycle: .init(onTimerEnd: "nope")).validate(), "the trigger names an operation like the others")
        let stopwatch: [GizmoViewV2] = [.init(id: "clock", component: "timer", bindings: ["startedAt": .init(source: .state, path: ["until"])])]
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(countdown(lifecycle: .init(onTimerEnd: "next"), views: stopwatch))) { error in
            XCTAssertEqual(error.localizedDescription, "lifecycle onTimerEnd runs \"next\" when a countdown ends, and no timer view binds until to a state key, so it would never run. Add a timer view with until bound to the state key holding the instant the countdown ends ({\"source\": \"state\", \"path\": [\"until\"]}), or remove onTimerEnd, then call gizmos_stage again.")
        }
        // A countdown inside a stack is found where it sits.
        let nested: [GizmoViewV2] = [.init(id: "box", component: "stack", children: [.init(id: "clock", component: "timer", bindings: ["until": .init(source: .state, path: ["until"])])])]
        XCTAssertEqual(GizmoComponentCatalog.countdownBinding(countdown(views: nested))?.path, ["until"])
        XCTAssertNil(GizmoComponentCatalog.countdownBinding(countdown(views: stopwatch)))
        // The guide says when it runs and what the operation is for.
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("onTimerEnd runs its operation once when the countdown a timer view's until binds reaches its instant, while the app is installed and placed on the ring or an edge, shown or not"), guide)
        XCTAssertTrue(guide.contains("and an instant already past when the app is placed or Gizmate starts runs it once, at once"), guide)
    }
}
