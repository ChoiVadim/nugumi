import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// "When something lands in Downloads, do this" could only be built as an
/// interval that listed the folder every few seconds and compared: a uv run
/// every few seconds, forever, to learn nothing almost every time.
@MainActor
final class GizmoPathTriggerTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-watch-\(UUID().uuidString)"))
    }

    private func sorter(id: String = "user.sorter", path: String,
                        inputs: [GizmoPortV2] = [.init(name: "path", type: .text)]) -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: "Sorter", origin: .user, experience: .app,
              operations: [.init(id: "sort", inputs: inputs, execution: .init(runtime: .python, entry: "main.py"))],
              views: [.init(id: "main", component: "text")],
              lifecycle: .init(onPathChange: "sort", watch: .init(path: path)),
              state: .init(defaultValue: .object(["seen": .array([])])),
              capabilities: ["execution.trusted-local", "watch.folder"])
    }

    private func install(_ manifest: GizmoManifestV2, in platform: GizmoPlatform) throws {
        let draft = try platform.packages.stage(manifest, files: ["main.py": Data("print('sort')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        platform.approvedPackageCapabilities = { _ in ["execution.trusted-local", "watch.folder"] }
        platform.authorizePackage = { _, _ in XCTFail("a run nobody is watching must not raise a card"); return false }
    }

    func testAFileLandingInTheFolderRunsItOnceAndTellsItTheFolder() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let watched = try GizmoDisk.ensure(directory.appendingPathComponent("Inbox"))
        let platform = GizmoPlatform(root: directory)
        try install(sorter(path: watched.path), in: platform)
        var runs = 0
        var handed: [String: GizmoValueV2] = [:]
        platform.pythonExecutor = { context in
            runs += 1
            handed = context.inputs
            return .init(outputs: [:])
        }
        let trigger = GizmoPathTrigger(platform: platform, debounce: 0.1) { _ in true }
        trigger.refresh()
        XCTAssertEqual(trigger.gizmoIDs, ["user.sorter"])
        defer { trigger.stop() }

        for index in 0..<5 {
            try Data("x".utf8).write(to: watched.appendingPathComponent("file-\(index).txt"))
        }
        try await waitUntil(timeout: 4) { runs >= 1 }
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(runs, 1, "five files copied in at once is one run, not five")
        XCTAssertEqual(handed["path"], .string(watched.path), "the script is told the folder rather than repeating it")
    }

    func testNothingWatchesForAGizmoNobodyPlaced() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let watched = try GizmoDisk.ensure(directory.appendingPathComponent("Inbox"))
        let platform = GizmoPlatform(root: directory)
        try install(sorter(path: watched.path), in: platform)
        let trigger = GizmoPathTrigger(platform: platform) { _ in false }
        trigger.refresh()
        XCTAssertEqual(trigger.gizmoIDs, [])
    }

    func testAnOperationWithNoPathPortIsRunAnyway() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let watched = try GizmoDisk.ensure(directory.appendingPathComponent("Inbox"))
        let platform = GizmoPlatform(root: directory)
        try install(sorter(path: watched.path, inputs: []), in: platform)
        var handed: [String: GizmoValueV2]? = nil
        platform.pythonExecutor = { context in handed = context.inputs; return .init(outputs: [:]) }
        let trigger = GizmoPathTrigger(platform: platform, debounce: 0.1) { _ in true }
        trigger.refresh()
        defer { trigger.stop() }
        trigger.run("user.sorter")
        try await waitUntil(timeout: 3) { handed != nil }
        XCTAssertEqual(handed, [:], "an undeclared port is not invented")
    }

    func testStagingRefusesAWatchThatWouldWatchNothing() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let watched = try GizmoDisk.ensure(directory.appendingPathComponent("Inbox"))
        let file = directory.appendingPathComponent("not-a-folder.txt")
        try Data("x".utf8).write(to: file)
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform)

        func stage(_ manifest: GizmoManifestV2) async throws -> GizmoValueV2 {
            try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest),
                                                                  "files": .object(["main.py": .string("print('x')")])]),
                                  sessionID: "mcp")
        }
        _ = try await stage(sorter(path: watched.path))

        await XCTAssertThrowsErrorAsync(try await stage(sorter(id: "user.gone", path: directory.appendingPathComponent("Nope").path))) { error in
            XCTAssertTrue(error.localizedDescription.contains("there is no"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("gizmos_stage again"), error.localizedDescription)
        }
        await XCTAssertThrowsErrorAsync(try await stage(sorter(id: "user.file", path: file.path))) { error in
            XCTAssertTrue(error.localizedDescription.contains("is a file, and a watch is on a folder"), error.localizedDescription)
        }
    }

    /// The person is told which folder before anything watches it.
    func testTheWatchIsDeclaredLikeEveryOtherThingThePersonIsAskedAbout() {
        var undeclared = sorter(path: "~/Downloads")
        undeclared.capabilities = ["execution.trusted-local"]
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(undeclared)) { error in
            XCTAssertTrue(error.localizedDescription.contains("must name watch.folder"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("~/Downloads"), error.localizedDescription)
        }
        var idle = sorter(path: "~/Downloads")
        idle.lifecycle = nil
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(idle)) { error in
            XCTAssertTrue(error.localizedDescription.contains("nothing would ever watch anything"), error.localizedDescription)
        }
        XCTAssertNotNil(GizmoComponentCatalog.permissions["watch.folder"])
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(sorter(path: "~/Downloads")))
    }

    func testTheProtocolHoldsAWatchToOneFolderAndOneTrigger() {
        XCTAssertNoThrow(try sorter(path: "~/Downloads").validate())
        XCTAssertNoThrow(try sorter(path: "/tmp").validate())
        for bad in ["Downloads", "./Downloads", "$HOME/Downloads", ""] {
            XCTAssertThrowsError(try sorter(path: bad).validate(), "\(bad) is not a folder a manifest can name") { error in
                XCTAssertTrue("\(error)".contains("absolute or starting with ~/"), "\(error)")
            }
        }
        var unpaired = sorter(path: "~/Downloads")
        unpaired.lifecycle = .init(onPathChange: "sort")
        XCTAssertThrowsError(try unpaired.validate())
        XCTAssertTrue(GizmoLifecycleV2.repeatingNames.contains("onPathChange"))
        XCTAssertEqual(GizmoComponentCatalog.lifecycleTriggerMoments["onPathChange"],
                       "every time its folder changes, shown or not, with nobody there to answer")
    }

    /// path is filled by the trigger, so it is not a port the person answers.
    func testAWatchedOperationMayNotAskThePersonAnythingElse() {
        var asking = sorter(path: "~/Downloads", inputs: [.init(name: "path", type: .text),
                                                          .init(name: "topic", type: .text, acquisition: ["ask"])])
        asking.capabilities = ["execution.trusted-local", "watch.folder"]
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(asking)) { error in
            XCTAssertTrue(error.localizedDescription.contains("every time its folder changes"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("\"topic\""), error.localizedDescription)
        }
        asking.operations = [.init(id: "sort", inputs: [.init(name: "path", type: .text, acquisition: ["ask"])],
                                   execution: .init(runtime: .python, entry: "main.py"))]
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(asking), "the trigger fills path, so it is never asked for")
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { XCTFail("timed out"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
