import AppKit
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 9, N1: an app with `onInterval` and `onClipboardChange` lost
/// state whenever the two runs overlapped. Each trigger queued only with
/// itself, so both runs read one revision, and whichever wrote second was
/// refused; over nine minutes four ticks and one copy vanished, and the
/// error said the result was kept. Runs of one app instance now go one at a
/// time, in arrival order, whichever trigger, button or agent started them,
/// and each sees the state the previous one wrote.
@MainActor
final class GizmoInstanceRunSerializationTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-instance-runs-\(UUID().uuidString)"))
    }

    /// r9.probe-watch: `tick` adds to `ticks`, `capture` appends its change
    /// count to `copies`; both return the whole state, as the guide says.
    private var probe: GizmoManifestV2 {
        .init(id: "user.probe", revision: "1", name: "Probe (passwords you copy pass through it)", origin: .user, experience: .app,
              operations: [.init(id: "tick", execution: .init(runtime: .python, entry: "main.py")),
                           .init(id: "capture",
                                 inputs: [.init(name: "text", type: .text, required: false), .init(name: "changeCount", type: .number, required: false)],
                                 outputs: [], execution: .init(runtime: .python, entry: "main.py")),
                           .init(id: "label", outputs: [.init(name: "result", type: .text)], execution: .init(runtime: .python, entry: "main.py"))],
              views: [.init(id: "main", component: "text")],
              lifecycle: .init(onClipboardChange: "capture", onInterval: "tick", intervalSeconds: 1),
              state: .init(defaultValue: .object(["ticks": .number(0), "copies": .array([]), "label": .string("")])))
    }

    private func install(_ platform: GizmoPlatform) throws {
        let draft = try platform.packages.stage(probe, files: ["main.py": Data("print('probe')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        platform.approvedPackageCapabilities = { _ in ["execution.trusted-local"] }
        platform.authorizePackage = { _, _ in XCTFail("a run nobody is watching must not raise a card"); return false }
    }

    /// What the probe's python does: read the state it was given, take a
    /// moment, return it changed.
    private static func advance(_ context: GizmoExecutionContext, delay: UInt64) async throws -> GizmoExecutionResult {
        var fields = context.state?.value.objectValue ?? [:]
        try await Task.sleep(nanoseconds: delay)
        if context.operation.id == "label" { return .init(outputs: ["result": .string("clicked")]) }
        if context.operation.id == "tick" {
            fields["ticks"] = .number((fields["ticks"]?.numberValue ?? 0) + 1)
        } else {
            fields["copies"] = .array((fields["copies"]?.arrayValue ?? []) + [context.inputs["changeCount"] ?? .null])
        }
        return .init(outputs: [:], state: .object(fields))
    }

    func testTwentyInterleavedTickAndCaptureRunsOfOneInstanceAllLandTheirState() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try install(platform)
        platform.pythonExecutor = { try await Self.advance($0, delay: 20_000_000) }
        let instance = GizmoPlatform.installedInstanceID(gizmoID: "user.probe")

        var started: [Task<GizmoRunV2, Error>] = []
        for index in 0..<20 {
            let operation = index.isMultiple(of: 2) ? "tick" : "capture"
            let inputs: [String: GizmoInputBindingV2] = operation == "capture" ? ["changeCount": .inline(.number(Double(index)))] : [:]
            started.append(Task { @MainActor in
                try await platform.run(gizmoID: "user.probe", operationID: operation, inputs: inputs,
                                       scope: .init(capabilities: ["execution.trusted-local"], sessionID: "home"), instanceID: instance)
            })
        }
        for task in started {
            let run = try await task.value
            XCTAssertEqual(run.status, .succeeded, "\(run.operationID): \(run.error ?? "")")
        }
        let state = try platform.states.state(instanceID: instance)
        XCTAssertEqual(state.value["ticks"], .number(10), "every tick landed")
        XCTAssertEqual(state.value["copies"], .array(stride(from: 1, to: 20, by: 2).map { .number(Double($0)) }), "every copy landed, in the order it arrived")
        XCTAssertEqual(state.revision, 20, "one write per run, none refused")
    }

    /// Through the two triggers the app really has: a copy made while the
    /// interval run is in flight queues behind it, and both keep their state.
    func testACopyDuringAnIntervalRunQueuesBehindItAndBothKeepTheirState() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try install(platform)
        platform.pythonExecutor = { context in
            try await Self.advance(context, delay: context.operation.id == "tick" ? 1_200_000_000 : 50_000_000)
        }
        let pasteboard = NSPasteboard(name: .init("gizmate-instance-runs-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let watcher = ClipboardWatcher(pasteboard: pasteboard, interval: 0.05)
        let copies = GizmoClipboardTrigger(platform: platform, watcher: watcher) { _ in true }
        let clock = GizmoIntervalTrigger(platform: platform, tickInterval: 0.05) { _ in true }
        copies.refresh()
        clock.refresh()
        defer { clock.stop(); watcher.stop() }

        // The first tick is due at one second and runs for 1.2 s; three copies
        // land inside that window.
        try await Task.sleep(nanoseconds: 1_200_000_000)
        var counts: [GizmoValueV2] = []
        for text in ["one", "two", "three"] {
            pasteboard.clearContents(); pasteboard.setString(text, forType: .string)
            counts.append(.number(Double(pasteboard.changeCount)))
            try await Task.sleep(nanoseconds: 150_000_000)
        }
        let instance = GizmoPlatform.installedInstanceID(gizmoID: "user.probe")
        try await waitUntil(timeout: 6) { (try? platform.states.state(instanceID: instance).value["copies"]?.arrayValue?.count) == 3 }

        let state = try platform.states.state(instanceID: instance)
        XCTAssertEqual(state.value["copies"], .array(counts), "every copy landed, in order")
        XCTAssertGreaterThanOrEqual(state.value["ticks"]?.numberValue ?? 0, 1, "the tick the copies overlapped landed too")
        let failed = platform.runs.runs.filter { $0.status == .failed }
        XCTAssertEqual(failed.map { "\($0.operationID): \($0.error ?? "")" }, [], "no run of the instance lost its state")
    }

    /// A button pressed while the tick is in flight: the pomodoro's Start beside
    /// its onInterval. The click's state write must land on the state the tick
    /// wrote, not be refused for a revision read when the button was pressed.
    func testAClickDuringAnIntervalRunWaitsForItAndWritesOnTheStateItLeft() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try install(platform)
        platform.pythonExecutor = { context in
            try await Self.advance(context, delay: context.operation.id == "tick" ? 300_000_000 : 0)
        }
        let instance = GizmoPlatform.installedInstanceID(gizmoID: "user.probe")
        let tick = Task { @MainActor in
            try await platform.run(gizmoID: "user.probe", operationID: "tick",
                                   scope: .init(capabilities: ["execution.trusted-local"], sessionID: "home"), instanceID: instance)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        let model = GizmoSurfaceModel(platform: platform, manifest: probe)
        model.run(action: .init(id: "set", event: "click", operation: "label", stateTarget: ["label"]))
        _ = try await tick.value
        await model.waitForIdle()

        XCTAssertNil(model.error, "the click was not refused for the tick that ran before it")
        let state = try platform.states.state(instanceID: instance)
        XCTAssertEqual(state.value["ticks"], .number(1))
        XCTAssertEqual(state.value["label"], .string("clicked"), "the click's write landed on the tick's state")
        XCTAssertEqual(state.revision, 2)
    }

    /// A write can still lose: an agent's state_update made while the run was
    /// going is ordered by no lane. Then the run fails, names the revision
    /// the state is at, and says the state was not written. It never claims a
    /// kept result: a whole-state run has nothing kept (tester1 round 9, N1,
    /// the A6 capture whose record held no outputs and no state).
    func testAWriteThatLosesToAnAgentsUpdateFailsSayingStateNotWritten() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try install(platform)
        let instance = GizmoPlatform.installedInstanceID(gizmoID: "user.probe")
        platform.pythonExecutor = { context in
            // state_update over MCP while the tick runs: revision 0 becomes 1.
            _ = try await MainActor.run {
                try platform.states.update(instanceID: instance, expectedRevision: 0,
                                           value: .object(["ticks": .number(40), "copies": .array([]), "label": .string("agent")]),
                                           definition: context.package.manifest.state)
            }
            return try await Self.advance(context, delay: 0)
        }
        var message = ""
        do {
            _ = try await platform.run(gizmoID: "user.probe", operationID: "tick",
                                       scope: .init(capabilities: ["execution.trusted-local"], sessionID: "home"), instanceID: instance)
            XCTFail("the write lost, so the run fails")
        } catch { message = error.localizedDescription }
        XCTAssertTrue(message.contains("state not written"), message)
        XCTAssertTrue(message.contains("revision 1"), "the current revision, to run again with: \(message)")
        XCTAssertFalse(message.lowercased().contains("kept"), message)
        let record = try XCTUnwrap(platform.runs.runs.last)
        XCTAssertEqual(record.status, .failed)
        XCTAssertEqual(record.error, message, "the record says the same")
        let state = try platform.states.state(instanceID: instance)
        XCTAssertEqual(state.value["ticks"], .number(40), "the agent's write stands")
        XCTAssertEqual(state.revision, 1)
    }

    /// The guide states the rule, so an agent writing a stateful app need not
    /// merge defensively or fear a tick during a copy.
    func testTheGuideSaysRunsOfOneInstanceGoOneAtATime() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("Runs of one app instance go one at a time, in the order they started, whichever trigger, button or agent started them, so each reads the state the previous one wrote."), guide)
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { XCTFail("timed out waiting for the runs"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
