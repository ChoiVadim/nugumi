import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 12, N7: `artifacts_read` of the note a placed reminder's
/// onInterval run produced answered "Allow this saved result before running
/// this operation.", and `artifacts_list` left it out. The agent is the
/// person, as for state_read: what the person's own runs made is theirs to
/// list, read and pass to a run. Another agent session's artifacts stay its own.
@MainActor
final class GizmoPersonsArtifactsTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-persons-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory)
        host = GizmoHostTools(platform: platform, library: GizmoLibraryService(
            packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        let manifest = GizmoManifestV2(id: "user.reminder", revision: "1", name: "Reminder", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "source", type: .text, required: false)],
                               outputs: [.init(name: "result", type: .text)], execution: .init(runtime: .prompt, instruction: "Echo"))])
        _ = try platform.packages.save(try platform.packages.stage(manifest, files: [:]).id)
        platform.promptExecutor = { context in .init(outputs: ["result": context.inputs["source"] ?? .string("Time to stand up.")]) }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func produced(in sessionID: String) async throws -> String {
        let run = try await platform.run(gizmoID: "user.reminder", scope: .init(sessionID: sessionID))
        return try XCTUnwrap(run.outputs["result"]).id
    }

    private func listed() async throws -> [String] {
        let page = try await host.handle("artifacts.list", params: .object(["gizmoID": .string("user.reminder")]), sessionID: "mcp")
        return page["artifacts"]?.arrayValue?.compactMap { $0["id"]?.stringValue } ?? []
    }

    func testWhatTheEdgesTheRingAndALifecycleRunMadeIsTheAgents() async throws {
        let surface = try await produced(in: GizmoPlatform.surfaceSession)
        let gesture = try await produced(in: "gesture:" + UUID().uuidString)
        let read = try await host.handle("artifacts.read", params: .object(["id": .string(surface)]), sessionID: "mcp")
        XCTAssertEqual(read["value"], .string("Time to stand up."))
        let listedIDs = try await listed()
        XCTAssertEqual(Set(listedIDs), [surface, gesture])

        let rerun = try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string("user.reminder"),
            "inputs": .object(["source": .object(["kind": .string("artifact"), "artifact": .object(["id": .string(gesture)])])]),
        ]), sessionID: "mcp")
        XCTAssertEqual(rerun["artifacts"]?.arrayValue?.first?["value"], .string("Time to stand up."), "a person's artifact binds as a run's input")
    }

    func testAnotherAgentSessionsArtifactStaysItsOwnAndTheRefusalSaysWhy() async throws {
        let other = try await produced(in: "another-agent")
        let listedIDs = try await listed()
        XCTAssertEqual(listedIDs, [])
        do {
            _ = try await host.handle("artifacts.read", params: .object(["id": .string(other)]), sessionID: "mcp")
            XCTFail("another agent session's artifact was read")
        } catch {
            XCTAssertEqual(MCPSession.errorText(error), "Artifact \(other) was made by another agent's session, and this session was not given it. artifacts_list names the ones this session can use.")
        }
        do {
            _ = try await host.handle("gizmos.run", params: .object([
                "gizmoID": .string("user.reminder"),
                "inputs": .object(["source": .object(["kind": .string("artifact"), "artifact": .object(["id": .string(other)])])]),
            ]), sessionID: "mcp")
            XCTFail("another agent session's artifact was bound")
        } catch {
            XCTAssertEqual(MCPSession.errorText(error), "input \"source\": artifact \(other) was made by another agent's session, and this session was not given it. artifacts_list names the ones this session can use.")
        }
    }

    func testThePersonsSessionsAreTheSurfacesTheRingAndLegacySurfaces() {
        XCTAssertTrue(GizmoPlatform.isPersonsSession("home"))
        XCTAssertTrue(GizmoPlatform.isPersonsSession("gesture:1B0F"))
        XCTAssertTrue(GizmoPlatform.isPersonsSession("legacy-surface:1B0F"))
        XCTAssertFalse(GizmoPlatform.isPersonsSession(MCPSession.sessionID))
        XCTAssertFalse(GizmoPlatform.isPersonsSession(nil))
    }
}
