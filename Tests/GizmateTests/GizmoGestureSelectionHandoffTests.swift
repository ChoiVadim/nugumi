import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester2 round 5, "Selection acquisition falls back after the 22:01
/// restart": a run started from the ring sat at "Waiting for input…" with
/// the fallback capsule on a prompt, a native and a python gizmo. The
/// selection log and the evidence screenshots later showed no text was
/// selected when those gestures fired, so the capsule was the contract
/// working, not breaking. This file pins that contract for every runtime,
/// since the same fallback would look the same either way.
///
/// A gesture reads the selection once, while the source app is still in
/// front, and hands the run what it read. A run given the text executes
/// with it and never reads, or asks consent to read, anything. A run given
/// an empty read goes to the port's next provider exactly once and never
/// reads the selection again, since a second read behind Gizmate's own
/// window could only inspect Gizmate. A saved gizmo the person allowed
/// shows no consent card on either path.
@MainActor
final class GizmoGestureSelectionHandoffTests: XCTestCase {
    private let selected = "The expert tool chosen for the job at hand."
    private let typed = "typed instead"

    private struct GestureRun {
        let run: GizmoRunV2
        let platform: GizmoPlatform
        /// Every set of capabilities `authorizePackage` was asked for.
        let asked: [Set<String>]
        /// Every provider the run asked `acquire` for, in order.
        let attempted: [String]
    }

    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-gesture-handoff-\(UUID().uuidString)"))
    }

    private func manifest(id: String, execution: GizmoExecutionV2, capabilities: [String] = []) -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: id, origin: .user,
              operations: [.init(id: "run", inputs: [.init(name: "source", type: .text, acquisition: ["selection", "ask"])],
                                 outputs: [.init(name: "result", type: .text)],
                                 execution: execution, capabilities: capabilities)])
    }

    /// Stages and saves the package, records its approval the way Allow or a
    /// harness call does, wires the approved set the way the app does, records
    /// every consent asked and every provider acquired, and returns the run
    /// started the way `snapshotSelectionThenRunGizmo` starts it after a read
    /// of `selectedText`.
    private func gestureRun(_ manifest: GizmoManifestV2, files: [String: Data] = [:], selectedText: String,
                            configure: (GizmoPlatform) -> Void) async throws -> GestureRun {
        let directory = try root()
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let draft = try platform.packages.stage(manifest, files: files)
        _ = try platform.packages.save(draft.id)
        let snapshot = try platform.package(manifest.id)
        try GizmoPackagePermission.approve(GizmoPlatform.requestedCapabilities(manifest), for: snapshot, root: directory)
        platform.approvedPackageCapabilities = { [weak platform] package in
            guard let platform, let file = try? GizmoPackagePermission.file(package, root: platform.root) else { return [] }
            return (try? GizmoDisk.read(Set<String>.self, from: file)) ?? []
        }
        var asked: [Set<String>] = []
        platform.authorizePackage = { _, missing in asked.append(missing); return true }
        var attempted: [String] = []
        platform.acquire = { [typed] port in
            attempted.append(port.acquisition.first ?? "?")
            return .init(value: .string(typed))
        }
        configure(platform)

        let captured = GizmateApp.gizmoGestureInputs(manifest, selectedText: selectedText)
        var scope = GizmoRunScope(capabilities: platform.approvedPackageCapabilities(snapshot), sessionID: "gesture:test")
        scope.triedAcquisitions = GizmateApp.gestureTriedAcquisitions(manifest, inputs: captured)
        if selectedText.isEmpty {
            XCTAssertEqual(captured, [:], "an empty read binds nothing")
            XCTAssertEqual(scope.triedAcquisitions, ["selection"], "an empty read is what the gesture tried")
        } else {
            XCTAssertEqual(captured["source"], .inline(.string(selectedText)), "the selection port is bound to what the gesture read")
            XCTAssertEqual(scope.triedAcquisitions, [], "a bound port was not 'tried'; only an empty read is")
        }

        let run = try await platform.run(gizmoID: manifest.id, operationID: "run", inputs: captured, scope: scope, revision: manifest.revision)
        return GestureRun(run: run, platform: platform, asked: asked, attempted: attempted)
    }

    private func assertHandedOver(_ result: GestureRun, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(result.run.status, .succeeded, result.run.error ?? "", file: file, line: line)
        XCTAssertEqual(try result.platform.artifacts.value(XCTUnwrap(result.run.outputs["result"])), .string(selected), file: file, line: line)
        XCTAssertEqual(result.attempted, [], "the run read nothing; the gesture handed it the selection", file: file, line: line)
        XCTAssertEqual(result.asked, [], "no consent card on a saved gizmo the person allowed", file: file, line: line)
    }

    private func assertAskedOnce(_ result: GestureRun, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(result.run.status, .succeeded, result.run.error ?? "", file: file, line: line)
        XCTAssertEqual(try result.platform.artifacts.value(XCTUnwrap(result.run.outputs["result"])), .string(typed), file: file, line: line)
        XCTAssertEqual(result.attempted, ["ask"], "an empty read goes to the next provider once and never re-reads the selection", file: file, line: line)
        XCTAssertEqual(result.asked, [], "no consent card on a saved gizmo the person allowed", file: file, line: line)
    }

    private var prompt: GizmoManifestV2 { manifest(id: "test.prompt", execution: .init(runtime: .prompt, instruction: "Echo")) }
    private var native: GizmoManifestV2 {
        manifest(id: "test.native", execution: .init(runtime: .native, capability: "capture.extract"), capabilities: ["capture.extract"])
    }
    private var python: GizmoManifestV2 { manifest(id: "test.python", execution: .init(runtime: .python, entry: "main.py")) }
    private let pythonFiles = ["main.py": Data("print(1)".utf8)]

    private func echo(_ platform: GizmoPlatform, _ manifest: GizmoManifestV2) {
        switch manifest.operations[0].execution.runtime {
        case .prompt: platform.promptExecutor = { context in .init(outputs: ["result": context.inputs["source"] ?? .null]) }
        case .native: platform.nativeExecutors["capture.extract"] = { context in .init(outputs: ["result": context.inputs["source"] ?? .null]) }
        case .python: platform.pythonExecutor = { context in .init(outputs: ["result": context.inputs["source"] ?? .null]) }
        }
    }

    // MARK: An empty gesture works on what the bar armed

    /// 2026-09-17: a drag in cmux armed the bar (the app copies on select, so
    /// the mouse-up read took its copy), then the middle button's quick menu
    /// ran Explain with an empty string, read again, got nothing from AX and
    /// nothing from a synthetic ⌘C, and said "couldn't read the selected text"
    /// beside the text the bar was showing.
    func testAnEmptyGestureTakesTheSelectionTheBarArmed() {
        XCTAssertEqual(GizmateApp.gestureSelection("", armed: selected), selected, "the quick menu and the shortcuts pass an empty string; the bar read the selection at the drag")
        XCTAssertEqual(GizmateApp.gestureSelection(typed, armed: selected), typed, "a gesture's own text wins over the bar's")
        XCTAssertEqual(GizmateApp.gestureSelection("", armed: nil), "", "nothing armed: the run reads now, as before")
    }

    // MARK: A non-empty read reaches the run

    func testAPromptRunReceivesTheSelectionTheGestureRead() async throws {
        try assertHandedOver(try await gestureRun(prompt, selectedText: selected) { echo($0, prompt) })
    }

    func testANativeRunReceivesTheSelectionTheGestureRead() async throws {
        try assertHandedOver(try await gestureRun(native, selectedText: selected) { echo($0, native) })
    }

    func testAPythonRunReceivesTheSelectionTheGestureRead() async throws {
        try assertHandedOver(try await gestureRun(python, files: pythonFiles, selectedText: selected) { echo($0, python) })
    }

    // MARK: An empty read goes to the next provider once

    func testAPromptRunWithAnEmptyReadAsksOnceAndNeverReadsTheSelection() async throws {
        try assertAskedOnce(try await gestureRun(prompt, selectedText: "") { echo($0, prompt) })
    }

    func testANativeRunWithAnEmptyReadAsksOnceAndNeverReadsTheSelection() async throws {
        try assertAskedOnce(try await gestureRun(native, selectedText: "") { echo($0, native) })
    }

    func testAPythonRunWithAnEmptyReadAsksOnceAndNeverReadsTheSelection() async throws {
        try assertAskedOnce(try await gestureRun(python, files: pythonFiles, selectedText: "") { echo($0, python) })
    }

    /// The pure half, unchanged from `7315d50`: an empty read marks
    /// `selection` as tried and binds nothing; a non-empty read binds the port
    /// and marks nothing.
    func testAnEmptyReadIsTriedAndABoundPortIsNot() {
        let empty = GizmateApp.gizmoGestureInputs(prompt, selectedText: "")
        XCTAssertEqual(empty, [:])
        XCTAssertEqual(GizmateApp.gestureTriedAcquisitions(prompt, inputs: empty), ["selection"])
        let bound = GizmateApp.gizmoGestureInputs(prompt, selectedText: selected)
        XCTAssertEqual(GizmateApp.gestureTriedAcquisitions(prompt, inputs: bound), [])
    }
}
