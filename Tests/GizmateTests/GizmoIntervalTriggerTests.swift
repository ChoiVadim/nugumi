import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 6, N1: nothing ran on a timer while an app was hidden, so
/// a pomodoro could not end on its own and "refresh every minute" only ran
/// while shown. `onInterval` runs every `intervalSeconds` whether or not
/// the resident is on screen, on one timer the app owns for every resident
/// that declares one; `onRefresh` keeps meaning "while shown".
@MainActor
final class GizmoIntervalTriggerTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-interval-\(UUID().uuidString)"))
    }

    private func timekeeper(id: String = "user.pomodoro", seconds: Double = 1) -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: "Pomodoro", origin: .user, experience: .app,
              operations: [.init(id: "tick", execution: .init(runtime: .python, entry: "main.py"))],
              views: [.init(id: "main", component: "text")],
              lifecycle: .init(onInterval: "tick", intervalSeconds: seconds),
              state: .init(defaultValue: .object(["ticks": .number(0)])))
    }

    private func install(_ manifest: GizmoManifestV2, in platform: GizmoPlatform) throws {
        let draft = try platform.packages.stage(manifest, files: ["main.py": Data("print('tick')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        platform.approvedPackageCapabilities = { _ in ["execution.trusted-local"] }
        platform.authorizePackage = { _, _ in XCTFail("a run nobody is watching must not raise a card"); return false }
    }

    func testAHiddenResidentWithAOneSecondIntervalRunsThreeTimesInThreeSeconds() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try install(timekeeper(), in: platform)
        var runs: [Date] = []
        platform.pythonExecutor = { _ in runs.append(Date()); return .init(outputs: [:]) }
        let trigger = GizmoIntervalTrigger(platform: platform, tickInterval: 0.05) { _ in true }
        trigger.refresh()
        XCTAssertEqual(trigger.gizmoIDs, ["user.pomodoro"])
        XCTAssertTrue(trigger.isTicking)

        let started = Date()
        try await waitUntil(timeout: 4) { runs.count >= 3 }
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertEqual(runs.count, 3, "one run per second, none before its second")
        XCTAssertGreaterThan(elapsed, 2.8, "the third run is due at three seconds, not at once")
        XCTAssertLessThan(elapsed, 3.6)

        // Unplaced: nothing keeps time any more.
        var placed = true
        let unplacing = GizmoIntervalTrigger(platform: platform, tickInterval: 0.05) { _ in placed }
        unplacing.refresh()
        placed = false
        unplacing.refresh()
        XCTAssertEqual(unplacing.gizmoIDs, [])
        XCTAssertFalse(unplacing.isTicking)
        trigger.stop()
    }

    func testOneTimerServesEveryResidentAndARunInProgressIsNotStacked() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try install(timekeeper(id: "user.a", seconds: 1), in: platform)
        try install(timekeeper(id: "user.b", seconds: 1), in: platform)
        var runs: [String] = []
        platform.pythonExecutor = { context in
            runs.append(context.package.manifest.id)
            try await Task.sleep(nanoseconds: 1_500_000_000)  // longer than the interval
            return .init(outputs: [:])
        }
        let trigger = GizmoIntervalTrigger(platform: platform, tickInterval: 0.05) { _ in true }
        trigger.refresh()
        defer { trigger.stop() }
        XCTAssertEqual(trigger.gizmoIDs, ["user.a", "user.b"])
        try await Task.sleep(nanoseconds: 2_300_000_000)
        XCTAssertEqual(runs.sorted(), ["user.a", "user.b"], "a run still going at its next due time is not stacked; the next starts after it")
    }

    /// The contract: an interval needs its operation and stays within a day.
    /// tester1 round 7 N3: an agent verified an unplaced timer, saw no tick,
    /// and had nothing to tell it why. The guide names the condition the
    /// trigger above holds.
    func testTheGuideSaysAnIntervalRunsOnlyOncePlaced() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("onInterval runs its operation every intervalSeconds (1…86400) while the app is installed and placed on the ring or an edge, shown or not"), guide)
        XCTAssertTrue(guide.contains("a draft never runs it, so preview the operation itself with gizmos_run"), guide)
    }

    func testTheManifestRefusesAnIntervalWithoutItsOperationOrOutOfRange() {
        var manifest = timekeeper()
        XCTAssertNoThrow(try manifest.validate())
        manifest.lifecycle = .init(intervalSeconds: 5)
        XCTAssertThrowsError(try manifest.validate())
        manifest.lifecycle = .init(onInterval: "tick", intervalSeconds: 0.5)
        XCTAssertThrowsError(try manifest.validate())
        manifest.lifecycle = .init(onInterval: "nope", intervalSeconds: 5)
        XCTAssertThrowsError(try manifest.validate())
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { XCTFail("timed out"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
