import Foundation
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// A gizmo that talks to a third party needs a key, and until now there was
/// nowhere to put one: state is plain JSON that state_read serves to every
/// connected agent, and a manifest is what gizmos_inspect returns. So the
/// whole class of "call this API for me" was unbuildable safely.
@MainActor
final class GizmoSecretTests: XCTestCase {
    private func temporary() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    private func manifest(_ id: String = "user.notion", secrets: [String] = ["NOTION_TOKEN"],
                          runtime: GizmoRuntimeV2 = .python) -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: "Notion", origin: .user,
              operations: [.init(id: "run", outputs: [.init(name: "text", type: .text)],
                                 execution: runtime == .python
                                     ? .init(runtime: .python, entry: "main.py")
                                     : .init(runtime: .prompt, instruction: "Hello"))],
              secrets: secrets)
    }

    func testASecretBelongsToOneGizmoAndSurvivesAnEditOfItsScript() throws {
        let directory = try temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GizmoSecretStore(root: directory)

        try store.set("secret-one", named: "NOTION_TOKEN", for: "user.notion")
        try store.set("secret-two", named: "NOTION_TOKEN", for: "user.other")
        XCTAssertEqual(store.value("NOTION_TOKEN", for: "user.notion"), "secret-one")
        XCTAssertEqual(store.value("NOTION_TOKEN", for: "user.other"), "secret-two",
                       "two gizmos wanting the same name hold their own")
        XCTAssertNil(store.value("NOTION_TOKEN", for: "user.nobody"))

        var edited = manifest()
        edited.revision = "2"
        XCTAssertEqual(store.environment(edited), ["NOTION_TOKEN": "secret-one"],
                       "the key was given to the gizmo, not to a revision of it")

        store.clear("NOTION_TOKEN", for: "user.notion")
        XCTAssertNil(store.value("NOTION_TOKEN", for: "user.notion"))
        XCTAssertEqual(store.value("NOTION_TOKEN", for: "user.other"), "secret-two", "clearing one clears one")

        try store.set("secret-two", named: "NOTION_TOKEN", for: "user.other")
        store.removeAll(for: "user.other")
        XCTAssertNil(store.value("NOTION_TOKEN", for: "user.other"), "a deleted gizmo takes its keys with it")
    }

    func testItIsWrittenTheWayEveryOtherCredentialHereIs() throws {
        let directory = try temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GizmoSecretStore(root: directory)
        try store.set("  padded-value\n", named: "TOKEN", for: "user.notion")
        XCTAssertEqual(store.value("TOKEN", for: "user.notion"), "padded-value", "a pasted key brings whitespace")

        let file = directory.appendingPathComponent("Secrets/\(GizmoDisk.key("user.notion"))/TOKEN")
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.int16Value, 0o600)

        XCTAssertThrowsError(try store.set("", named: "TOKEN", for: "user.notion")) { error in
            XCTAssertTrue(error.localizedDescription.contains("value null to clear"), error.localizedDescription)
        }
        for bad in ["lowercase", "9LEADING", "_LEADING", "HAS-DASH", "../ESCAPE", "", String(repeating: "A", count: 65)] {
            XCTAssertFalse(GizmoSecretStore.isValidName(bad), "\(bad) is not a name a secret can have")
            XCTAssertThrowsError(try store.set("v", named: bad, for: "user.notion"))
            XCTAssertNil(store.value(bad, for: "user.notion"))
        }
        XCTAssertTrue(GizmoSecretStore.isValidName("NOTION_TOKEN"))
    }

    /// A key the person sets and no run ever reads is worse than a refusal.
    func testStagingRefusesASecretNothingCouldEverRead() {
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest()))
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(secrets: ["notion_token"]))) { error in
            XCTAssertTrue(error.localizedDescription.contains("not a name a secret can have"), error.localizedDescription)
        }
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(secrets: ["A_TOKEN", "A_TOKEN"]))) { error in
            XCTAssertTrue(error.localizedDescription.contains("names the same secret twice"), error.localizedDescription)
        }
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(runtime: .prompt))) { error in
            XCTAssertTrue(error.localizedDescription.contains("no operation runs python"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("only runtime handed an environment"), error.localizedDescription)
        }
    }

    /// A script handed a missing key fails inside a third party's error text,
    /// which is what the person would have read.
    func testARunStopsBeforeTheScriptWhenADeclaredSecretHasNoValue() async throws {
        let directory = try temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let definition = manifest()
        let draft = try platform.packages.stage(definition, files: ["main.py": Data("print('never')".utf8)])
        platform.authorize = { _, _ in true }
        platform.pythonExecutor = { _ in
            XCTFail("the script must not start when its key is missing")
            return .init(outputs: [:])
        }
        do {
            _ = try await platform.run(gizmoID: definition.id, inputs: [:], draftID: draft.id)
            XCTFail("the run should have stopped")
        } catch {
            let message = error.localizedDescription
            XCTAssertTrue(message.contains("NOTION_TOKEN"), message)
            XCTAssertTrue(message.contains("gizmos_secret"), "the refusal names the call that fixes it: \(message)")
            XCTAssertTrue(message.contains("never read back"), message)
        }

        try platform.secrets.set("real-token", named: "NOTION_TOKEN", for: definition.id)
        var handed: [String: String] = [:]
        platform.pythonExecutor = { context in
            handed = context.secrets
            return .init(outputs: ["text": .string("ok")])
        }
        _ = try await platform.run(gizmoID: definition.id, inputs: [:], draftID: draft.id)
        XCTAssertEqual(handed, ["NOTION_TOKEN": "real-token"])
    }

    /// Activation needs a passing preview and a preview needs the key, so a
    /// gizmo only ever staged has to take one through the call an agent has
    /// (tester2 2026-09-23: a Notion gizmo answered "No gizmo exists" and
    /// could never be installed). The test above set the store directly,
    /// which is why the host method's refusal went unseen.
    func testADraftTakesItsSecretThroughTheHostSoItsPreviewCanPass() async throws {
        let directory = try temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform)
        let definition = manifest()
        let draft = try platform.packages.stage(definition, files: ["main.py": Data("print('x')".utf8)])
        XCTAssertNil(try? platform.package(definition.id), "the fixture must be staged and not installed")

        let set = try await host.handle("gizmos.secret", params: .object([
            "gizmoID": .string(definition.id), "name": .string("NOTION_TOKEN"), "value": .string("draft-token"),
        ]), sessionID: "mcp")
        XCTAssertEqual(set["secrets"], .array([.object(["name": .string("NOTION_TOKEN"), "set": .bool(true)])]))

        platform.authorize = { _, _ in true }
        var handed: [String: String] = [:]
        platform.pythonExecutor = { context in
            handed = context.secrets
            return .init(outputs: ["text": .string("ok")])
        }
        _ = try await platform.run(gizmoID: definition.id, inputs: [:], draftID: draft.id)
        XCTAssertEqual(handed, ["NOTION_TOKEN": "draft-token"])

        await XCTAssertThrowsErrorAsync(try await host.handle("gizmos.secret", params: .object([
            "gizmoID": .string("user.nobody"), "name": .string("NOTION_TOKEN"), "value": .string("x"),
        ]), sessionID: "mcp")) { error in
            XCTAssertTrue(error.localizedDescription.contains("user.nobody"), error.localizedDescription)
        }
    }

    /// The same deadlock one revision later: an installed gizmo whose new
    /// draft declares a secret the installed revision does not (tester1
    /// 2026-09-23 had to build under a new id to get past it).
    func testALaterDraftsNewSecretIsAccepted() async throws {
        let directory = try temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform)
        let first = try platform.packages.stage(manifest(secrets: []), files: ["main.py": Data("print('x')".utf8)])
        _ = try platform.packages.save(first.id)
        var keyed = manifest(secrets: ["NOTION_TOKEN"])
        keyed.revision = "2"
        _ = try platform.packages.stage(keyed, files: ["main.py": Data("print('y')".utf8)])
        XCTAssertEqual(try platform.package(keyed.id).manifest.secrets, [], "the fixture's installed revision must not declare it")

        let set = try await host.handle("gizmos.secret", params: .object([
            "gizmoID": .string(keyed.id), "name": .string("NOTION_TOKEN"), "value": .string("later-token"),
        ]), sessionID: "mcp")
        XCTAssertEqual(set["secrets"], .array([.object(["name": .string("NOTION_TOKEN"), "set": .bool(true)])]))
        XCTAssertEqual(platform.secrets.value("NOTION_TOKEN", for: keyed.id), "later-token")
    }

    /// Write-only means write-only: no call returns it, and none reports a
    /// length or a prefix either, since both are something to guess from.
    func testNoReplyCarriesTheValue() async throws {
        let directory = try temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform)
        let definition = manifest()
        let draft = try platform.packages.stage(definition, files: ["main.py": Data("print('x')".utf8)])
        _ = try platform.packages.save(draft.id)

        let before = try await host.handle("gizmos.inspect", params: .object(["gizmoID": .string(definition.id)]), sessionID: "mcp")
        XCTAssertEqual(before["secrets"], .array([.object(["name": .string("NOTION_TOKEN"), "set": .bool(false)])]))

        let set = try await host.handle("gizmos.secret", params: .object([
            "gizmoID": .string(definition.id), "name": .string("NOTION_TOKEN"), "value": .string("swordfish-1234"),
        ]), sessionID: "mcp")
        XCTAssertEqual(set["secrets"], .array([.object(["name": .string("NOTION_TOKEN"), "set": .bool(true)])]))

        let after = try await host.handle("gizmos.inspect", params: .object(["gizmoID": .string(definition.id)]), sessionID: "mcp")
        for reply in [set, after] {
            let text = String(decoding: try JSONEncoder().encode(reply), as: UTF8.self)
            XCTAssertFalse(text.contains("swordfish"), "a reply carried the value: \(text)")
            XCTAssertFalse(text.contains("14"), "nor its length")
        }
        XCTAssertEqual(platform.secrets.value("NOTION_TOKEN", for: definition.id), "swordfish-1234", "it was really stored")

        let cleared = try await host.handle("gizmos.secret", params: .object([
            "gizmoID": .string(definition.id), "name": .string("NOTION_TOKEN"), "value": .null,
        ]), sessionID: "mcp")
        XCTAssertEqual(cleared["secrets"], .array([.object(["name": .string("NOTION_TOKEN"), "set": .bool(false)])]))

        await XCTAssertThrowsErrorAsync(try await host.handle("gizmos.secret", params: .object([
            "gizmoID": .string(definition.id), "name": .string("UNDECLARED"), "value": .string("x"),
        ]), sessionID: "mcp")) { error in
            XCTAssertTrue(error.localizedDescription.contains("declares no secret named"), error.localizedDescription)
        }
    }

    /// The last mile, through real uv: the name is in the script's own
    /// environment, and a secret named PATH does not take the interpreter
    /// with it.
    func testTheScriptReadsItsSecretAndCannotShadowTheRuntimesOwn() async throws {
        let uv = ["/opt/homebrew/bin/uv", NSHomeDirectory() + "/.local/bin/uv"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let uv else { throw XCTSkip("uv is required for the Python integration test") }
        guard FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/python3") else { throw XCTSkip("Local Python is required for this offline test") }
        let directory = try temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let definition = GizmoManifestV2(id: "user.keyed", revision: "1", name: "Keyed", origin: .user,
            operations: [.init(id: "run", outputs: [.init(name: "seen", type: .text), .init(name: "path", type: .text)],
                               execution: .init(runtime: .python, entry: "main.py"))],
            secrets: ["NOTION_TOKEN", "PATH"])
        let script = """
        import json, os, pathlib
        pathlib.Path(os.environ['GIZMO_RESULT_FILE']).write_text(json.dumps({
            'outputs': {'seen': os.environ.get('NOTION_TOKEN', 'absent'), 'path': os.environ['PATH']}
        }))
        """
        let draft = try platform.packages.stage(definition, files: ["main.py": Data(script.utf8)])
        platform.authorize = { _, _ in true }
        try platform.secrets.set("real-token", named: "NOTION_TOKEN", for: definition.id)
        try platform.secrets.set("/nowhere", named: "PATH", for: definition.id)
        let environments = platform.pythonEnvironments
        platform.pythonExecutor = { context in
            try await GizmoPythonExecutor.execute(context, uv: URL(fileURLWithPath: uv), environments: environments, environment: [
                "PATH": "/opt/homebrew/bin:/usr/bin:/bin", "HOME": directory.path,
                "UV_CACHE_DIR": directory.appendingPathComponent("cache").path,
                "UV_PYTHON": "/opt/homebrew/bin/python3", "UV_PYTHON_DOWNLOADS": "never",
            ])
        }
        let run = try await platform.run(gizmoID: definition.id, inputs: [:], draftID: draft.id)
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["seen"])), .string("real-token"))
        // uv puts the run's environment ahead of what it was handed, so PATH
        // is not the string passed in; what matters is whose it is not.
        let path = try XCTUnwrap(platform.artifacts.value(XCTUnwrap(run.outputs["path"])).stringValue)
        XCTAssertFalse(path.contains("/nowhere"), "a secret never overrides the runtime's own name: \(path)")
        XCTAssertTrue(path.contains("/usr/bin"), path)
    }

    /// Every manifest on every Mac was written before this field existed.
    func testAManifestWrittenBeforeSecretsExistedStillDecodes() throws {
        let old = """
        {"schemaVersion":2,"id":"user.old","revision":"1","name":"Old","origin":"user",
         "operations":[{"id":"run","execution":{"runtime":"python","entry":"main.py"}}]}
        """
        let decoded = try JSONDecoder().decode(GizmoManifestV2.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.secrets, [], "absent is none, not a decode failure")
        XCTAssertNoThrow(try decoded.validate())
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(decoded))
    }
}

func XCTAssertThrowsErrorAsync<T>(_ expression: @autoclosure () async throws -> T,
                                  file: StaticString = #filePath, line: UInt = #line,
                                  _ handler: (Error) -> Void) async {
    do {
        _ = try await expression()
        XCTFail("expected an error", file: file, line: line)
    } catch {
        handler(error)
    }
}
