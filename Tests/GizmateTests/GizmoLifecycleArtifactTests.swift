import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 18 D3: a countdown's onInterval left 11 artifacts and as
/// many run records in five minutes, 2,880 a day, 86,400 at a tick a
/// second, and only a purge took them away. A run a lifecycle trigger
/// starts (onRefresh, onClipboardChange, onInterval, onSchedule, onPathChange, onTimerEnd) leaves
/// nothing behind: an output nothing binds goes to state and its
/// deliveries only, an output a view binds is kept as the latest run's
/// artifact alone, and each run replaces the earlier surface runs of its
/// operation. retain on an output keeps every run. A person's press, an
/// agent's gizmos_run and onMount keep every output.
@MainActor
final class GizmoLifecycleArtifactTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-lifecycle-artifacts-\(UUID().uuidString)"))
    }

    private static let stateView = GizmoViewV2(id: "main", component: "text", bindings: ["content": .init(source: .state, path: ["ticks"])])
    private static let outputView = GizmoViewV2(id: "main", component: "text", bindings: ["content": .init(source: .output, operation: "tick", name: "count")])

    private func counter(retain: Bool = false, views: [GizmoViewV2] = [stateView]) -> GizmoManifestV2 {
        .init(id: "user.counter", revision: "1", name: "Counter", origin: .user, experience: .app,
              operations: [.init(id: "tick", outputs: [.init(name: "count", type: .number, retain: retain)],
                                 execution: .init(runtime: .python, entry: "main.py"))],
              views: views,
              lifecycle: .init(onInterval: "tick", intervalSeconds: 1),
              state: .init(defaultValue: .object(["ticks": .number(0)])))
    }

    /// Installed, with a script that counts in state and returns the count
    /// as its output; `executions` counts what ran.
    private func install(_ manifest: GizmoManifestV2, in platform: GizmoPlatform, executions: @escaping () -> Void) throws {
        let draft = try platform.packages.stage(manifest, files: ["main.py": Data("print('tick')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        platform.approvedPackageCapabilities = { _ in ["execution.trusted-local"] }
        platform.pythonExecutor = { context in
            executions()
            let ticks = (context.state?.value["ticks"]?.numberValue ?? 0) + 1
            return .init(outputs: ["count": .number(ticks)], state: .object(["ticks": .number(ticks)]))
        }
    }

    /// Three ticks of the interval, with the trigger stopped and the last
    /// run finished before returning.
    private func tick(_ manifest: GizmoManifestV2, in platform: GizmoPlatform) async throws -> Int {
        var executions = 0
        try install(manifest, in: platform) { executions += 1 }
        let trigger = GizmoIntervalTrigger(platform: platform, tickInterval: 0.05) { _ in true }
        trigger.refresh()
        try await waitUntil(timeout: 6) { executions >= 3 }
        trigger.stop()
        try await waitUntil(timeout: 2) { platform.activeRunIDs.isEmpty }
        return executions
    }

    private var instance: String { GizmoPlatform.installedInstanceID(gizmoID: "user.counter") }

    func testThreeTicksLeaveNoArtifactOneRecordAndTheStateTheyWrote() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let executions = try await tick(counter(), in: platform)
        XCTAssertEqual(platform.artifacts.artifacts.count, 0, "an output nothing binds is kept nowhere")
        let records = platform.runs.runs.filter { $0.gizmoID == "user.counter" }
        XCTAssertEqual(records.count, 1, "each tick replaces the record of the one before")
        XCTAssertEqual(records.first?.status, .succeeded)
        XCTAssertTrue(records.first?.outputs.isEmpty == true)
        let state = try platform.states.state(instanceID: instance, definition: counter().state)
        XCTAssertEqual(state.value["ticks"], .number(Double(executions)), "its outputs went to state")

        // The same operation run by an agent keeps its output and its record.
        let run = try await platform.run(gizmoID: "user.counter", operationID: "tick",
                                         scope: .init(capabilities: ["execution.trusted-local"], sessionID: "mcp", headless: true), instanceID: instance)
        XCTAssertEqual(run.outputs.count, 1)
        XCTAssertEqual(platform.artifacts.artifacts.count, 1)
        XCTAssertEqual(platform.runs.runs.filter { $0.gizmoID == "user.counter" }.count, 2)
    }

    /// The next-three-events resident: a native operation's table bound by
    /// a list, refreshed by onInterval. It keeps one artifact, the latest.
    func testABoundOutputKeepsTheLatestTicksArtifactAlone() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let executions = try await tick(counter(views: [Self.outputView]), in: platform)
        let records = platform.runs.runs.filter { $0.gizmoID == "user.counter" }
        XCTAssertEqual(records.count, 1)
        let reference = try XCTUnwrap(records.first?.outputs["count"])
        XCTAssertEqual(platform.artifacts.artifacts.map(\.id), [reference.id], "the latest run's artifact alone")
        XCTAssertEqual(try platform.artifacts.value(reference), .number(Double(executions)))
        let onDisk = try FileManager.default.contentsOfDirectory(atPath: platform.artifacts.directory.path)
        XCTAssertEqual(onDisk.count, 1, "the replaced artifacts left the disk: \(onDisk)")
    }

    func testAnOutputThatSaysRetainKeepsEveryTick() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let executions = try await tick(counter(retain: true), in: platform)
        let records = platform.runs.runs.filter { $0.gizmoID == "user.counter" }
        XCTAssertEqual(records.count, executions)
        XCTAssertEqual(platform.artifacts.artifacts.count, executions)
        XCTAssertTrue(records.allSatisfy { $0.outputs["count"] != nil })
    }

    /// A view may bind what a repeating trigger's operation produces, as the
    /// events resident does; retain on an output nothing repeats would do
    /// nothing, so it is refused and says where it belongs.
    func testRetainOnAnOutputIsForARepeatingTriggerAloneAndBoundOutputsStage() throws {
        XCTAssertEqual(GizmoLifecycleV2().repeating.map(\.name), ["onRefresh", "onClipboardChange", "onInterval", "onSchedule", "onPathChange", "onTimerEnd"])
        XCTAssertEqual(GizmoLifecycleV2().triggers.count, GizmoLifecycleV2().repeating.count + 2, "onMount and onUnmount are the ones that do not repeat")
        XCTAssertNoThrow(try counter(views: [Self.outputView]).validate())
        XCTAssertNoThrow(try counter(retain: true).validate())
        XCTAssertTrue(counter(views: [Self.outputView]).binds(output: "count", of: "tick"))
        XCTAssertFalse(counter().binds(output: "count", of: "tick"))
        XCTAssertFalse(counter(views: [Self.outputView]).binds(output: "count", of: "other"))
        var nested = counter(views: [.init(id: "card", component: "card", children: [Self.outputView])])
        XCTAssertTrue(nested.binds(output: "count", of: "tick"), "a child's binding counts")
        nested.views = [.init(id: "form", component: "form", actions: [.init(id: "save", event: "submit", operation: "tick", inputs: [:])])]
        XCTAssertFalse(nested.binds(output: "count", of: "tick"))
        var idle = counter(retain: true)
        idle.lifecycle = nil
        XCTAssertThrowsError(try idle.validate()) { error in
            XCTAssertEqual(error.localizedDescription, "$.operations.tick.outputs.count.retain: retain on an output keeps the artifact of a lifecycle run (onRefresh, onClipboardChange, onInterval, onSchedule, onPathChange, onTimerEnd), and none runs operation \"tick\": every other run keeps every output as an artifact already, and an input's retain keeps the value it received")
        }
        var mounted = counter(retain: true)
        mounted.lifecycle = .init(onMount: "tick")
        XCTAssertThrowsError(try mounted.validate(), "onMount keeps its outputs already")
    }

    func testTheGuideAndTheSchemaSayALifecycleRunLeavesNothingBehind() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("A run onRefresh, onClipboardChange, onInterval or onTimerEnd starts leaves nothing behind: its outputs go to the state the operation returns and its deliveries, an output a view binds is kept as one artifact, the latest run's, and each such run replaces the records and artifacts of the earlier runs of its operation"), guide)
        XCTAssertTrue(guide.contains("an output with retain true keeps every such run instead. A person's press, an agent's gizmos_run and onMount keep every output as an artifact."), guide)
        XCTAssertTrue(guide.contains("a run leaves an artifact for each output it produced (a lifecycle run only for an output a view binds, the latest run's)"), guide)
        XCTAssertTrue(GizmoWireSchemaV2.json.contains("On an output: a run a lifecycle trigger started (onRefresh, onClipboardChange, onInterval, onSchedule, onPathChange, onTimerEnd) keeps an artifact only for an output a view binds, and only the latest run's"), GizmoWireSchemaV2.json)
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { XCTFail("timed out"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
