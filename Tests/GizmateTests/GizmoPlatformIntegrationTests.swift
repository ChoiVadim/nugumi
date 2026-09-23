import Foundation
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class GizmoPlatformIntegrationTests: XCTestCase {
    @MainActor func testRealPythonJSONChannelsMultipleOutputsAndPreviewAttestation() async throws {
        let uv = ["/opt/homebrew/bin/uv", NSHomeDirectory() + "/.local/bin/uv"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let uv else { throw XCTSkip("uv is required for the Python integration test") }
        guard FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/python3") else { throw XCTSkip("Local Python is required for this offline test") }
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let definition = GizmoManifestV2(id: "user.python-test", revision: "1", name: "JSON tool", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "count", type: .number)],
                outputs: [.init(name: "count", type: .number), .init(name: "report", type: .file)],
                execution: .init(runtime: .python, entry: "main.py", config: ["timeoutSeconds": .number(1e100)]))])
        let script = """
        import json, os, pathlib
        request = json.loads(pathlib.Path(os.environ['GIZMO_INPUT_FILE']).read_text())
        assert 'GIZMO_TEST_SECRET' not in os.environ
        print('this is a log, not JSON')
        output = pathlib.Path(os.environ['GIZMO_WORKSPACE']) / 'report.txt'
        output.write_text('saved')
        pathlib.Path(os.environ['GIZMO_RESULT_FILE']).write_text(json.dumps({
            'outputs': {'count': request['inputs']['count'] + 1, 'report': {'path': str(output)}}
        }))
        """
        let draft = try platform.packages.stage(definition, files: ["main.py": Data(script.utf8)])
        XCTAssertThrowsError(try platform.packages.save(draft.id, requiringPreview: true))
        platform.authorize = { _, requested in requested == ["execution.trusted-local"] }
        let environments = platform.pythonEnvironments
        platform.pythonExecutor = { context in
            try await GizmoPythonExecutor.execute(context, uv: URL(fileURLWithPath: uv), environments: environments, environment: [
                "PATH": "/opt/homebrew/bin:/usr/bin:/bin", "HOME": directory.path,
                "UV_CACHE_DIR": directory.appendingPathComponent("cache").path,
                "UV_PYTHON": "/opt/homebrew/bin/python3", "UV_PYTHON_DOWNLOADS": "never",
                "GIZMO_TEST_SECRET": "synthetic-test-value"
            ])
        }
        let run = try await platform.run(gizmoID: definition.id, inputs: ["count": .inline(.number(2))], draftID: draft.id)
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["count"])), .number(3))
        let report = try platform.artifacts.value(XCTUnwrap(run.outputs["report"]))
        XCTAssertEqual(try String(contentsOfFile: XCTUnwrap(report["path"]?.stringValue), encoding: .utf8), "saved")
        XCTAssertTrue(platform.logs[run.id]?.contains("this is a log") == true)
        let restarted = GizmoPackageStore(root: directory)
        XCTAssertTrue(restarted.drafts.first?.previewSucceeded == true)
        _ = try restarted.save(draft.id, requiringPreview: true)
        XCTAssertEqual(restarted.packages.count, 1)
    }

    @MainActor func testHostDraftAndArtifactOwnershipSurviveRestart() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform)
        let definition = GizmoManifestV2(id: "user.host-test", revision: "1", name: "Host", origin: .user,
            operations: [.init(id: "run", outputs: [.init(name: "text", type: .text)], execution: .init(runtime: .prompt, instruction: "Hello"))])
        platform.promptExecutor = { _ in .init(outputs: ["text": .string("hello")]) }
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: definition)]), sessionID: "one")
        let request: GizmoValueV2 = .object(["gizmoID": .string(definition.id), "draftID": try XCTUnwrap(staged["draftID"])])
        do { _ = try await host.handle("gizmos.run", params: request, sessionID: "two"); XCTFail("private draft") } catch {}
        _ = try await host.handle("gizmos.run", params: request, sessionID: "one")
        let resumed = GizmoHostTools(platform: platform)
        let own = try await resumed.handle("artifacts.list", params: .object([:]), sessionID: "one")
        let other = try await resumed.handle("artifacts.list", params: .object([:]), sessionID: "two")
        XCTAssertEqual(own["artifacts"]?.arrayValue?.count, 1)
        XCTAssertEqual(other["artifacts"]?.arrayValue?.count, 0)
    }

    @MainActor func testAllLegacyKindsAndBuiltInIDsHaveValidCommonDefinitions() throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ToolsStore(directoryURL: directory, migrateLegacy: false)
        let suite = "gizmo-platform-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let overrides = BuiltInOverridesStore(defaults: defaults)
        for id in RingActionID.allCases {
            let snapshot = GizmoLegacyAdapter.builtIn(id, overrides: overrides, root: directory)
            try snapshot.manifest.validate()
            XCTAssertEqual(snapshot.manifest.id, ToolRef.builtIn(id).storageID)
        }
        for kind in ToolKind.allCases {
            let tool = GizmateTool(name: kind.rawValue, kind: kind, prompt: "Test")
            let snapshot = GizmoLegacyAdapter.generated(tool, store: store)
            try snapshot.manifest.validate()
            XCTAssertEqual(snapshot.manifest.id, ToolRef.generated(tool.id).storageID)
        }
        var app = GizmateTool(name: "Old surface", kind: .python, input: .none, output: .surface)
        app.prompt = ""
        try GizmoLegacyAdapter.generated(app, store: store).manifest.validate()
    }

    /// A new state version is carried forward, not refused: "requires a
    /// migration" had no call that could run one, and an Instagram resident
    /// an agent upgraded showed that sentence and nothing else (2026-09-23).
    @MainActor func testANewStateVersionCarriesWhatStillFitsAndKeepsTheOld() throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GizmoStateStore(directory: directory)
        let first = GizmoStateDefinitionV2(defaultValue: .object(["items": .array([]), "count": .string("")]), version: 1)
        let initial = try store.state(instanceID: "app", definition: first)
        let saved = try store.update(instanceID: "app", expectedRevision: initial.revision,
                                     value: .object(["items": .array([.string("chat")]), "count": .string("15")]), definition: first)
        let next = GizmoStateDefinitionV2(defaultValue: .object(["items": .array([]), "count": .number(0), "thread": .null]), version: 2)

        let carried = try GizmoStateStore(directory: directory).state(instanceID: "app", definition: next)
        XCTAssertEqual(carried.version, 2)
        XCTAssertEqual(carried.revision, saved.revision + 1)
        XCTAssertEqual(carried.value, .object(["items": .array([.string("chat")]), "count": .number(0), "thread": .null]),
                       "a key of the same kind is kept, a changed kind takes the default, a new key its default")
        let backups = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".v1.json") }
        XCTAssertEqual(backups.count, 1, "the old snapshot is kept beside the new one")
        XCTAssertEqual(try store.state(instanceID: "app", definition: next).version, 2, "the cached copy moves too")

        XCTAssertEqual(GizmoStateStore.carry(.object(["a": .object(["b": .number(1), "gone": .bool(true)])]),
                                             into: .object(["a": .object(["b": .number(0), "c": .string("")])])),
                       .object(["a": .object(["b": .number(1), "c": .string("")])]))
    }
}
