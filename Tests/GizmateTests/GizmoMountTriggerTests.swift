import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 18 D5: a placed resident's badge was blank until its first
/// onInterval, one interval after placement, since onMount ran only when
/// the panel opened. A resident with a badge fills it when placed and when
/// Gizmate starts: onMount runs once then, or onInterval when there is no
/// onMount, shown or not.
@MainActor
final class GizmoMountTriggerTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-mount-\(UUID().uuidString)"))
    }

    private func weather(id: String = "user.weather", lifecycle: GizmoLifecycleV2?, badge: Bool = true) -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: "Weather", origin: .user, experience: .app,
              operations: [.init(id: "read", execution: .init(runtime: .python, entry: "main.py")),
                           .init(id: "tick", execution: .init(runtime: .python, entry: "main.py"))],
              views: [.init(id: "main", component: "text", bindings: ["content": .init(source: .state, path: ["temperature"])])],
              lifecycle: lifecycle,
              state: .init(defaultValue: .object(["temperature": .string("")])),
              badge: badge ? .init(source: .state, path: ["temperature"]) : nil)
    }

    private func install(_ manifest: GizmoManifestV2, in platform: GizmoPlatform) throws {
        let draft = try platform.packages.stage(manifest, files: ["main.py": Data("print('read')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        platform.approvedPackageCapabilities = { _ in ["execution.trusted-local"] }
        platform.authorizePackage = { _, _ in XCTFail("a run nobody is watching must not raise a card"); return false }
    }

    func testAPlacedResidentWithABadgeRunsItsOnMountOnceAndTheTabReadsWhatItWrote() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let manifest = weather(lifecycle: .init(onMount: "read", onInterval: "tick", intervalSeconds: 60))
        try install(manifest, in: platform)
        var runs: [String] = []
        platform.pythonExecutor = { context in
            runs.append(context.operation.id)
            return .init(outputs: [:], state: .object(["temperature": .string("16°C")]))
        }
        var placed = true
        let trigger = GizmoMountTrigger(platform: platform) { _ in placed }
        let badge = try XCTUnwrap(DockCatalog.badge(for: manifest, platform: platform))
        XCTAssertNil(badge.read(), "blank before anything ran")

        trigger.refresh()
        XCTAssertEqual(trigger.gizmoIDs, ["user.weather"])
        try await waitUntil { runs.count == 1 }
        XCTAssertEqual(runs, ["read"], "onMount, not the interval's operation")
        try await waitUntil { badge.read() != nil }
        XCTAssertEqual(badge.read(), "16°C", "the tab reads what the run wrote")

        // The same placement, refreshed for any other reason, runs nothing more.
        trigger.refresh()
        trigger.refresh()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(runs.count, 1)

        // Unplaced, then placed again: filled again.
        placed = false
        trigger.refresh()
        XCTAssertEqual(trigger.gizmoIDs, [])
        placed = true
        trigger.refresh()
        try await waitUntil { runs.count == 2 }
        XCTAssertEqual(runs, ["read", "read"])
    }

    func testAResidentWithABadgeAndNoOnMountRunsItsIntervalOperationAtOnce() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try install(weather(lifecycle: .init(onInterval: "tick", intervalSeconds: 60)), in: platform)
        var runs: [String] = []
        platform.pythonExecutor = { context in runs.append(context.operation.id); return .init(outputs: [:]) }
        let trigger = GizmoMountTrigger(platform: platform) { _ in true }
        trigger.refresh()
        try await waitUntil { runs.count == 1 }
        XCTAssertEqual(runs, ["tick"], "the battery's minute does not have to pass first")
    }

    func testAResidentWithNoBadgeOrNothingToRunIsLeftAlone() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try install(weather(id: "user.plain", lifecycle: .init(onMount: "read"), badge: false), in: platform)
        try install(weather(id: "user.quiet", lifecycle: nil), in: platform)
        var runs = 0
        platform.pythonExecutor = { _ in runs += 1; return .init(outputs: [:]) }
        let trigger = GizmoMountTrigger(platform: platform) { _ in true }
        trigger.refresh()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(trigger.gizmoIDs, [], "no badge: onMount stays the panel's; a badge nothing runs for is the person's")
        XCTAssertEqual(runs, 0)
        XCTAssertNil(GizmoMountTrigger.operation(filling: weather(lifecycle: .init(onMount: "read"), badge: false)))
        XCTAssertEqual(GizmoMountTrigger.operation(filling: weather(lifecycle: .init(onMount: "read", onInterval: "tick", intervalSeconds: 5))), "read")
        XCTAssertEqual(GizmoMountTrigger.operation(filling: weather(lifecycle: .init(onInterval: "tick", intervalSeconds: 5))), "tick")
    }

    /// The guide names the rule, so an agent that builds a badge knows the
    /// tab is filled at placement and need not run the gizmo once itself.
    func testTheGuideSaysABadgeIsFilledAtPlacementAndAtStart() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("onMount runs when the app is shown, and once when the app is placed and once when Gizmate starts if the app has a badge, shown or not, so the tab shows its value from the moment it appears"), guide)
        XCTAssertTrue(guide.contains("an app with a badge and no onMount runs its onInterval then instead"), guide)
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { XCTFail("timed out"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
