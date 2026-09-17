import Foundation
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// gizmos_run answered only when the run had finished, and a python run was
/// capped at fifteen minutes, so "download this and tell me when it's done"
/// was not a gizmo at all: there was no way to start something and ask after
/// it, and nothing to ask.
@MainActor
final class GizmoBackgroundRunTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-background-\(UUID().uuidString)"))
    }

    private func manifest(background: GizmoValueV2 = .bool(true), timeout: GizmoValueV2? = nil,
                          runtime: GizmoRuntimeV2 = .python) -> GizmoManifestV2 {
        var config: [String: GizmoValueV2] = ["background": background]
        if let timeout { config["timeoutSeconds"] = timeout }
        return .init(id: "user.download", revision: "1", name: "Download", origin: .user,
                     operations: [.init(id: "run", outputs: [.init(name: "text", type: .text)],
                                        execution: runtime == .python
                                            ? .init(runtime: .python, entry: "main.py", config: config)
                                            : .init(runtime: .prompt, instruction: "Hi", config: config))])
    }

    func testAnOperationSaysItIsLongAndOnlyAScriptCanBe() {
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest()))
        XCTAssertTrue(GizmoPythonExecutor.isBackground(manifest().operations[0]))
        XCTAssertFalse(GizmoPythonExecutor.isBackground(manifest(background: .bool(false)).operations[0]))

        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(background: .string("yes")))) { error in
            XCTAssertTrue(error.localizedDescription.contains("it is true or false"), error.localizedDescription)
        }
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(runtime: .prompt))) { error in
            XCTAssertTrue(error.localizedDescription.contains("config.background is a python key"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("neither is long enough to watch"), error.localizedDescription)
        }
    }

    /// The fifteen minute cap is there because a foreground run blocks
    /// whoever asked. Nothing blocks on a background one.
    func testTheCeilingIsADayForWorkNobodyIsWaitingOn() {
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest(timeout: .number(7200))))
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(background: .bool(false), timeout: .number(7200)))) { error in
            XCTAssertTrue(error.localizedDescription.contains("above the maximum of 900 seconds"), error.localizedDescription)
        }
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(timeout: .number(90000)))) { error in
            XCTAssertTrue(error.localizedDescription.contains("above the maximum of 86400 seconds"), error.localizedDescription)
        }
        XCTAssertEqual(GizmoPythonExecutor.timeoutSeconds(7200, background: true), 7200)
        XCTAssertEqual(GizmoPythonExecutor.timeoutSeconds(7200, background: false), 900, "a saved package is clamped, not broken")
    }

    func testTheRunIsStartedRatherThanWaitedForAndIsWatchedByID() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform)
        let definition = manifest()
        let draft = try platform.packages.stage(definition, files: ["main.py": Data("print('x')".utf8)])
        _ = try platform.packages.save(draft.id)

        var release: CheckedContinuation<Void, Never>?
        platform.pythonExecutor = { context in
            // The script says how far it has got, wherever it has got to.
            try? Data(#"{"fraction":0.25,"note":"1 of 4"}"#.utf8)
                .write(to: context.workspace.appendingPathComponent(GizmoPythonExecutor.progressFile))
            await withCheckedContinuation { release = $0 }
            return .init(outputs: ["text": .string("done")])
        }

        let started = Date()
        let reply = try await host.handle("gizmos.run", params: .object(["gizmoID": .string("user.download")]), sessionID: "mcp")
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "it did not wait for the work")
        XCTAssertEqual(reply["background"], .bool(true))
        let runID = try XCTUnwrap(reply["runID"]?.stringValue)
        XCTAssertTrue(try XCTUnwrap(reply["next"]?.stringValue).contains("runs_inspect"), "the reply says how to watch it")
        XCTAssertNil(reply["artifacts"], "there is nothing to read yet")

        try await waitUntil { platform.progress(of: runID) != nil }
        let running = try await host.handle("runs.inspect", params: .object(["runID": .string(runID)]), sessionID: "mcp")
        XCTAssertEqual(running["status"], .string("running"))
        XCTAssertEqual(running["live"], .bool(true))
        XCTAssertEqual(running["progress"]?["note"], .string("1 of 4"))
        XCTAssertNil(running["artifacts"], "artifacts come with success")

        release?.resume()
        try await waitUntil { platform.runs.runs.first { $0.id == runID }?.status == .succeeded }
        let done = try await host.handle("runs.inspect", params: .object(["runID": .string(runID)]), sessionID: "mcp")
        XCTAssertEqual(done["status"], .string("succeeded"))
        XCTAssertEqual(done["live"], .bool(false), "nothing is working on it any more")
        XCTAssertEqual(done["artifacts"]?.arrayValue?.count, 1)

        let listed = try await host.handle("runs.inspect", params: .object([:]), sessionID: "mcp")
        XCTAssertEqual(listed["runs"]?.arrayValue?.count, 1)
        await XCTAssertThrowsErrorAsync(try await host.handle("runs.inspect", params: .object(["runID": .string("nope")]), sessionID: "mcp")) { error in
            XCTAssertTrue(error.localizedDescription.contains("lists the recent ones"), error.localizedDescription)
        }
    }

    func testStoppingOneEndsItCancelledAndStoppingAFinishedOneSaysSo() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform)
        let draft = try platform.packages.stage(manifest(), files: ["main.py": Data("print('x')".utf8)])
        _ = try platform.packages.save(draft.id)
        platform.pythonExecutor = { _ in
            try await Task.sleep(nanoseconds: 30_000_000_000)
            return .init(outputs: [:])
        }
        let reply = try await host.handle("gizmos.run", params: .object(["gizmoID": .string("user.download")]), sessionID: "mcp")
        let runID = try XCTUnwrap(reply["runID"]?.stringValue)

        let stopped = try await host.handle("runs.cancel", params: .object(["runID": .string(runID)]), sessionID: "mcp")
        XCTAssertEqual(stopped["stopped"], .bool(true))
        try await waitUntil { platform.runs.runs.first { $0.id == runID }?.status == .cancelled }
        XCTAssertEqual(platform.runs.runs.first { $0.id == runID }?.error, "Stopped.")

        let again = try await host.handle("runs.cancel", params: .object(["runID": .string(runID)]), sessionID: "mcp")
        XCTAssertEqual(again["stopped"], .bool(false))
        XCTAssertTrue(try XCTUnwrap(again["next"]?.stringValue).contains("already cancelled"), "\(again)")
    }

    /// The honest limit, said where an agent reads it rather than found out.
    func testTheGuideSaysNothingSurvivesGizmateClosing() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("config.background"), guide.count.description)
        XCTAssertTrue(guide.contains("Nothing survives Gizmate closing"))
        XCTAssertTrue(guide.contains("GIZMO_PROGRESS_FILE"))
        XCTAssertTrue(guide.contains("delivery notification rather than assuming somebody is watching"))
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { XCTFail("timed out"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
