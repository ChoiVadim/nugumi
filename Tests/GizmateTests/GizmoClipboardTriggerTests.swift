import AppKit
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 3, request 7: "everything I copy today" was built as a
/// two-second poller that missed copies and stopped when the edge collapsed.
/// A copy is now an event a placed resident reacts to, shown or not.
@MainActor
final class GizmoClipboardTriggerTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-clipboard-\(UUID().uuidString)"))
    }

    /// A "copied today" resident: python, one state object, `capture` on
    /// every clipboard change.
    private func resident(id: String = "user.copied") -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: "Copied today", origin: .user, experience: .app,
              operations: [.init(id: "capture", inputs: [], outputs: [], execution: .init(runtime: .python, entry: "main.py"))],
              views: [.init(id: "main", component: "text")],
              lifecycle: .init(onClipboardChange: "capture"),
              state: .init(defaultValue: .object(["count": .number(0)])))
    }

    func testAPlacedResidentRunsOnAProgrammaticPasteboardWriteAndAnUnplacedOneDoesNot() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let draft = try platform.packages.stage(resident(), files: ["main.py": Data("print('captures')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        // Approved once already; a run nobody is watching never asks.
        platform.approvedPackageCapabilities = { _ in ["execution.trusted-local"] }
        platform.authorizePackage = { _, _ in XCTFail("a background run must not raise a card"); return false }
        var operations: [String] = []
        platform.pythonExecutor = { context in
            operations.append(context.operation.id)
            let count = (context.state?.value["count"]?.numberValue ?? 0) + 1
            return .init(outputs: [:], state: .object(["count": .number(count)]))
        }
        let pasteboard = NSPasteboard(name: .init("gizmate-clipboard-trigger-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let watcher = ClipboardWatcher(pasteboard: pasteboard, interval: 0.05)
        var placed = true
        let trigger = GizmoClipboardTrigger(platform: platform, watcher: watcher) { _ in placed }

        trigger.refresh()
        XCTAssertEqual(trigger.gizmoIDs, ["user.copied"])
        XCTAssertTrue(watcher.isWatching)

        pasteboard.clearContents()
        pasteboard.setString("hunter2", forType: .string)
        let instance = GizmoPlatform.installedInstanceID(gizmoID: "user.copied")
        try await waitUntil { (try? platform.states.state(instanceID: instance).value["count"]) == .number(1) }
        XCTAssertEqual(operations, ["capture"])
        XCTAssertEqual(try platform.states.state(instanceID: instance).revision, 1, "the instance the edge and state_read show")

        // A second copy is a second run, on the state the first one left.
        pasteboard.clearContents()
        pasteboard.setString("correct horse", forType: .string)
        try await waitUntil { (try? platform.states.state(instanceID: instance).value["count"]) == .number(2) }
        XCTAssertEqual(operations, ["capture", "capture"])

        // Unplaced: nobody listens, and nothing reads the pasteboard any more.
        placed = false
        trigger.refresh()
        XCTAssertEqual(trigger.gizmoIDs, [])
        XCTAssertFalse(watcher.isWatching)
    }

    func testAResidentWithoutTheTriggerLeavesThePasteboardUnread() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var quiet = resident(id: "user.quiet")
        quiet.lifecycle = nil
        let draft = try platform.packages.stage(quiet, files: ["main.py": Data("print('x')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        let pasteboard = NSPasteboard(name: .init("gizmate-clipboard-quiet-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let watcher = ClipboardWatcher(pasteboard: pasteboard, interval: 0.05)
        let trigger = GizmoClipboardTrigger(platform: platform, watcher: watcher) { _ in true }
        trigger.refresh()
        XCTAssertEqual(trigger.gizmoIDs, [])
        XCTAssertFalse(watcher.isWatching, "the fixture discriminates: only the trigger makes the pasteboard worth reading")
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { XCTFail("timed out waiting for the resident to run"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
