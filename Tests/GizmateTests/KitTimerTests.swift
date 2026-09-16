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
            XCTAssertEqual(error.localizedDescription, "view \"clock\" (timer) binds no startedAt, so nothing can start it: the readout counts from the instant that key holds. Bind startedAt to a state key ({\"source\": \"state\", \"path\": [\"startedAt\"]}) that the start button's operation sets to time.time() and the stop button's sets back to null, and elapsed to the key holding the seconds counted before it, then call gizmos_stage again.")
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
        XCTAssertEqual(timer.bindings, ["title", "startedAt", "elapsed"])
        XCTAssertEqual(timer.events, [])
        XCTAssertEqual(timer.config, [:], "no styling")
        XCTAssertTrue(timer.summary.contains("seconds since 1970"), timer.summary)
        XCTAssertTrue(timer.summary.contains("no run per tick"), timer.summary)
        XCTAssertTrue(GizmoComponentCatalog.kitRule.contains("timer for elapsed time counted on the screen from an instant in state, with no run per tick"))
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
}
