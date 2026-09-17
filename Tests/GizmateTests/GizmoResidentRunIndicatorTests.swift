import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// The spinner and the cancel floated over a resident are for a run the
/// person asked for. A resident measuring itself every second through
/// onRefresh showed a spinner every second (2026-09-17), so a lifecycle run
/// keeps `isRunning` (the interval skips a tick while one is going) and
/// leaves `isRunningForPerson` off.
@MainActor
final class GizmoResidentRunIndicatorTests: XCTestCase {
    func testALifecycleRunShowsNoSpinnerAndAPersonsRunDoes() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gizmate-indicator-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let manifest = GizmoManifestV2(
            id: "user.usage", revision: "1", name: "Usage", origin: .user, experience: .app,
            operations: [.init(id: "measure", inputs: [], outputs: [], execution: .init(runtime: .python, entry: "main.py"))],
            views: [.init(id: "main", component: "text")],
            lifecycle: .init(onRefresh: "measure", refreshIntervalSeconds: 1),
            state: .init(defaultValue: .object(["rows": .array([])])))
        let draft = try platform.packages.stage(manifest, files: ["main.py": Data("print('measure')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        platform.approvedPackageCapabilities = { _ in ["execution.trusted-local"] }
        let gate = AsyncStream<Void>.makeStream()
        platform.pythonExecutor = { _ in
            for await _ in gate.stream { break }
            return .init(outputs: [:], state: .object(["rows": .array([])]))
        }
        let model = GizmoSurfaceModel(platform: platform, manifest: manifest, initialRun: nil)

        model.run("measure", mayRequestPermission: false, lifecycle: true)
        XCTAssertTrue(model.isRunning, "the interval skips a tick while a measurement is going")
        XCTAssertFalse(model.isRunningForPerson, "nobody asked for this run, so nothing spins")
        gate.continuation.yield()
        await model.waitForIdle()
        XCTAssertFalse(model.isRunning)

        model.run("measure", mayRequestPermission: false)
        XCTAssertTrue(model.isRunningForPerson, "the person pressed the disc, so the spinner and the cancel show")
        gate.continuation.yield()
        await model.waitForIdle()
        XCTAssertFalse(model.isRunningForPerson, "and go when it ends")
        XCTAssertFalse(model.isRunning)
    }
}
