import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 18, request 5: "count down to the next top of the hour"
/// was a python tick every 30 seconds rewriting a badge, since the timer
/// only counted up and nothing fired at zero. `onTimerEnd` runs once when
/// the countdown a timer view binds reaches its instant, shown or not, on
/// one clock the app owns for every resident that declares one.
@MainActor
final class GizmoTimerEndTriggerTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-timer-end-\(UUID().uuidString)"))
    }

    private func countdown(id: String = "user.top-of-hour") -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: "Top of the hour", origin: .user, experience: .app,
              operations: [.init(id: "end", execution: .init(runtime: .python, entry: "main.py"))],
              views: [.init(id: "clock", component: "timer", bindings: ["until": .init(source: .state, path: ["until"])])],
              lifecycle: .init(onTimerEnd: "end"),
              state: .init(defaultValue: .object(["until": .null])))
    }

    private func install(_ manifest: GizmoManifestV2, in platform: GizmoPlatform) throws {
        let draft = try platform.packages.stage(manifest, files: ["main.py": Data("print('ended')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        platform.approvedPackageCapabilities = { _ in ["execution.trusted-local"] }
        platform.authorizePackage = { _, _ in XCTFail("a run nobody is watching must not raise a card"); return false }
    }

    private func write(_ until: GizmoValueV2, to manifest: GizmoManifestV2, in platform: GizmoPlatform) throws {
        let instance = GizmoPlatform.installedInstanceID(gizmoID: manifest.id)
        let state = try platform.states.state(instanceID: instance, definition: manifest.state)
        _ = try platform.states.update(instanceID: instance, expectedRevision: state.revision, value: .object(["until": until]), definition: manifest.state)
    }

    func testTheEndRunsOnceAtTheInstantAndANewInstantArmsItAgain() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let manifest = countdown()
        try install(manifest, in: platform)
        var runs: [Date] = []
        platform.pythonExecutor = { _ in runs.append(Date()); return .init(outputs: [:]) }
        let trigger = GizmoTimerEndTrigger(platform: platform, tickInterval: 0.05) { _ in true }
        defer { trigger.stop() }
        trigger.refresh()
        XCTAssertEqual(trigger.gizmoIDs, ["user.top-of-hour"])
        XCTAssertTrue(trigger.isTicking)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(runs.count, 0, "nothing to count down to yet")

        // Armed: the end is a second away, and the run comes at it, not before.
        let end = Date().timeIntervalSince1970 + 1
        try write(.number(end), to: manifest, in: platform)
        let armed = Date()
        try await waitUntil(timeout: 3) { runs.count >= 1 }
        XCTAssertEqual(runs.count, 1)
        XCTAssertGreaterThan(Date().timeIntervalSince(armed), 0.9, "at the instant, not at once")
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(runs.count, 1, "once per instant")
        try write(.number(end), to: manifest, in: platform)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(runs.count, 1, "the same instant written again is the same instant")

        // A new instant, as an ISO date, arms it again.
        let next = ISO8601DateFormatter().string(from: Date(timeIntervalSinceNow: 2))
        try write(.string(next), to: manifest, in: platform)
        try await waitUntil(timeout: 4) { runs.count >= 2 }
        XCTAssertEqual(runs.count, 2)

        // An instant already past when first seen ends now: once, and written
        // again it is the same instant; cleared, nothing counts.
        try write(.number(Date().timeIntervalSince1970 - 10), to: manifest, in: platform)
        try await waitUntil(timeout: 2) { runs.count >= 3 }
        XCTAssertEqual(runs.count, 3, "past when first seen: it ends now")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(runs.count, 3, "once")
        try write(.null, to: manifest, in: platform)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(runs.count, 3)

        // Unplaced: nothing keeps time any more.
        var placed = true
        let unplacing = GizmoTimerEndTrigger(platform: platform, tickInterval: 0.05) { _ in placed }
        unplacing.refresh()
        XCTAssertEqual(unplacing.gizmoIDs, ["user.top-of-hour"])
        placed = false
        unplacing.refresh()
        XCTAssertEqual(unplacing.gizmoIDs, [])
        XCTAssertFalse(unplacing.isTicking)
    }

    /// tester1 round 19 N4: a countdown to the top of the hour re-armed
    /// itself in onTimerEnd, and stopped at 0:00 after any restart across
    /// the hour, since an instant already past when Gizmate started never
    /// ran. Now it runs once at the start (or at placement), so the
    /// operation writes the next instant and the countdown goes on.
    func testAnInstantAlreadyPastWhenTheClockStartsRunsOnceSoAResidentReArmsItself() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let manifest = countdown()
        try install(manifest, in: platform)
        try write(.number(Date().timeIntervalSince1970 - 5), to: manifest, in: platform)
        var runs = 0
        platform.pythonExecutor = { _ in
            runs += 1
            // The first run re-arms to half a second ahead; the second clears.
            let next: GizmoValueV2 = runs == 1 ? .number(Date().timeIntervalSince1970 + 0.5) : .null
            return .init(outputs: [:], state: .object(["until": next]))
        }
        let trigger = GizmoTimerEndTrigger(platform: platform, tickInterval: 0.05) { _ in true }
        defer { trigger.stop() }
        trigger.refresh()
        try await waitUntil(timeout: 2) { runs >= 1 }
        XCTAssertEqual(runs, 1, "Gizmate starting after the end, or an app placed with a stale end, runs it at once")
        try await waitUntil(timeout: 3) { runs >= 2 }
        XCTAssertEqual(runs, 2, "the instant the first run wrote came, and ran it again")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(runs, 2, "cleared: nothing counts")
        // A resident with no countdown or no trigger is not watched.
        var stopwatch = countdown(id: "user.stopwatch")
        stopwatch.lifecycle = nil
        try install(stopwatch, in: platform)
        trigger.refresh()
        XCTAssertEqual(trigger.gizmoIDs, ["user.top-of-hour"])
    }

    /// The guide names the rule the trigger holds, so an agent building a
    /// countdown that re-arms itself knows a restart across its end recovers,
    /// and one whose end means once should clear until as it fires.
    func testTheGuideSaysAPastInstantRunsOnceWhenPlacedOrStarted() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("an instant already past when the app is placed or Gizmate starts runs it once, at once, so a countdown that re-arms itself recovers from a restart across its end"), guide)
        XCTAssertTrue(guide.contains("an end that means once should write until to null as it fires, or every start runs it again"), guide)
    }

    /// Every trigger the schema knows has a moment in the refusal table, and
    /// the protocol walks the same list; a case added to one side alone
    /// fails here, not in a tester's round.
    func testEveryLifecycleTriggerHasItsMomentAndTheProtocolWalksIt() throws {
        let schema = try GizmoWireSchemaV2.value()
        let properties = schema["$defs"]?["GizmoLifecycleV2"]?["properties"]?.objectValue ?? [:]
        let triggers = Set(properties.filter { $0.value["type"]?.stringValue == "string" }.map(\.key))
        XCTAssertEqual(triggers, Set(GizmoComponentCatalog.lifecycleTriggerMoments.keys))
        XCTAssertEqual(triggers, Set(GizmoLifecycleV2().triggers.map(\.name)))
        XCTAssertTrue(triggers.contains("onTimerEnd"))
        XCTAssertNotEqual(triggers.union(["onStray"]), Set(GizmoComponentCatalog.lifecycleTriggerMoments.keys), "the fixture discriminates")
        // A trigger's operation waiting on the person is refused by name.
        var manifest = countdown()
        manifest.operations[0].inputs = [.init(name: "note", type: .text, acquisition: ["ask"])]
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest)) { error in
            XCTAssertTrue(error.localizedDescription.contains("lifecycle onTimerEnd runs \"end\": a trigger binds no inputs, so it would ask when the countdown ends, shown or not, with nobody there to answer"), error.localizedDescription)
        }
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { XCTFail("timed out"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
