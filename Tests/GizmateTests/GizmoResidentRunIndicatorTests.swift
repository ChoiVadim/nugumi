import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// A resident draws no spinner and no cancel at all (2026-09-23): it is
/// current on its own, and it closes like any panel. `isRunning` stays, so
/// the interval skips a tick while a run is going.
@MainActor
final class GizmoResidentRunIndicatorTests: XCTestCase {
    func testALifecycleRunKeepsIsRunningSoTheIntervalSkipsATick() async throws {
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
        gate.continuation.yield()
        await model.waitForIdle()
        XCTAssertFalse(model.isRunning)

    }
}
