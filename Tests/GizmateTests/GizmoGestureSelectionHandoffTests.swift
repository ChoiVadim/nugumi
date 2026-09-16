import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester2 round 5, "Selection acquisition falls back after the 22:01
/// restart": a run started from the ring or a shortcut sat at "Waiting for
/// input…" with the fallback capsule although text was selected. The
/// gesture reads the selection once, while the source app is still in
/// front, and hands the run what it read; the run must execute with that
/// text and never read, or ask consent to read, the selection again. This
/// is the contract for every runtime, since the same fallback was seen on a
/// prompt, a native and a python gizmo.
@MainActor
final class GizmoGestureSelectionHandoffTests: XCTestCase {
    private let selected = "The expert tool chosen for the job at hand."

    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-gesture-handoff-\(UUID().uuidString)"))
    }

    private func manifest(id: String, execution: GizmoExecutionV2, capabilities: [String] = []) -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: id, origin: .user,
              operations: [.init(id: "run", inputs: [.init(name: "source", type: .text, acquisition: ["selection", "ask"])],
                                 outputs: [.init(name: "result", type: .text)],
                                 execution: execution, capabilities: capabilities)])
    }

    /// Stages and saves the package, refuses every acquisition, records every
    /// consent asked, and returns the run started the way a gesture starts it.
    private func gestureRun(_ manifest: GizmoManifestV2, files: [String: Data] = [:],
                            configure: (GizmoPlatform) -> Void) async throws -> (run: GizmoRunV2, platform: GizmoPlatform, asked: [Set<String>]) {
        let directory = try root()
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let draft = try platform.packages.stage(manifest, files: files)
        _ = try platform.packages.save(draft.id)
        var asked: [Set<String>] = []
        platform.authorizePackage = { _, missing in asked.append(missing); return true }
        platform.acquire = { port in
            XCTFail("the run read \(port.acquisition.first ?? "?") for \(port.name) although the gesture handed it the selection")
            throw GizmoPlatformError.missingInput(port.name)
        }
        configure(platform)

        // What `snapshotSelectionThenRunGizmo` does with a non-empty read.
        let captured = GizmateApp.gizmoGestureInputs(manifest, selectedText: selected)
        var scope = GizmoRunScope(capabilities: platform.approvedPackageCapabilities(try platform.package(manifest.id)),
                                  sessionID: "gesture:test")
        scope.triedAcquisitions = GizmateApp.gestureTriedAcquisitions(manifest, inputs: captured)
        XCTAssertEqual(captured["source"], .inline(.string(selected)), "the selection port is bound to what the gesture read")
        XCTAssertEqual(scope.triedAcquisitions, [], "a bound port was not 'tried'; only an empty read is")

        let run = try await platform.run(gizmoID: manifest.id, operationID: "run", inputs: captured, scope: scope, revision: manifest.revision)
        return (run, platform, asked)
    }

    private func assertHandedOver(_ result: (run: GizmoRunV2, platform: GizmoPlatform, asked: [Set<String>]),
                                  file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(result.run.status, .succeeded, result.run.error ?? "", file: file, line: line)
        XCTAssertEqual(try result.platform.artifacts.value(XCTUnwrap(result.run.outputs["result"])), .string(selected), file: file, line: line)
        XCTAssertFalse(result.asked.contains { $0.contains("input.selection") },
                       "no consent card for a selection read the gesture already did: \(result.asked)", file: file, line: line)
    }

    func testAPromptRunReceivesTheSelectionTheGestureRead() async throws {
        let manifest = manifest(id: "test.prompt", execution: .init(runtime: .prompt, instruction: "Echo"))
        let result = try await gestureRun(manifest) { platform in
            platform.promptExecutor = { context in .init(outputs: ["result": context.inputs["source"] ?? .null]) }
        }
        try assertHandedOver(result)
    }

    func testANativeRunReceivesTheSelectionTheGestureRead() async throws {
        let manifest = manifest(id: "test.native", execution: .init(runtime: .native, capability: "capture.extract"),
                                capabilities: ["capture.extract"])
        let result = try await gestureRun(manifest) { platform in
            platform.nativeExecutors["capture.extract"] = { context in .init(outputs: ["result": context.inputs["source"] ?? .null]) }
        }
        try assertHandedOver(result)
    }

    func testAPythonRunReceivesTheSelectionTheGestureRead() async throws {
        let manifest = manifest(id: "test.python", execution: .init(runtime: .python, entry: "main.py"))
        let result = try await gestureRun(manifest, files: ["main.py": Data("print(1)".utf8)]) { platform in
            platform.pythonExecutor = { context in .init(outputs: ["result": context.inputs["source"] ?? .null]) }
        }
        try assertHandedOver(result)
    }

    /// The other half of the contract, unchanged from `7315d50`: an empty
    /// read marks `selection` as tried, and the run goes to the next
    /// provider at once instead of reading Gizmate's own window.
    func testAnEmptyReadIsTriedAndABoundPortIsNot() {
        let manifest = manifest(id: "test.prompt", execution: .init(runtime: .prompt, instruction: "Echo"))
        let empty = GizmateApp.gizmoGestureInputs(manifest, selectedText: "")
        XCTAssertEqual(empty, [:])
        XCTAssertEqual(GizmateApp.gestureTriedAcquisitions(manifest, inputs: empty), ["selection"])
        let bound = GizmateApp.gizmoGestureInputs(manifest, selectedText: selected)
        XCTAssertEqual(GizmateApp.gestureTriedAcquisitions(manifest, inputs: bound), [])
    }
}
