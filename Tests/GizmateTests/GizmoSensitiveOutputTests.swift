import AppKit
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 12 N3: a generated password went to the clipboard as asked
/// and stayed forever as a plaintext artifact, previewed by artifacts_list to
/// every connected agent, and no output could opt out. An output port with
/// sensitive true is delivered and kept nowhere.
@MainActor
final class GizmoSensitiveOutputTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!
    private var pasteboard: NSPasteboard!
    private let secret = "_@uh{=p8W(i.kZPS^oLLr;#@"

    override func setUpWithError() throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-sensitive-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory)
        host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        pasteboard = NSPasteboard(name: .init("gizmate-sensitive-\(UUID().uuidString)"))
        let board = pasteboard!
        platform.nativeExecutors["delivery.clipboard"] = { context in try GizmoNativeExecutors.copy(context, to: board) }
        platform.pythonExecutor = { [secret] _ in .init(outputs: ["password": .string(secret)], logs: "made one\n") }
    }

    override func tearDown() {
        pasteboard?.releaseGlobally()
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func generator(sensitive: Bool = true, delivery: GizmoDeliveryV2? = .clipboard) -> GizmoManifestV2 {
        .init(id: "user.password", revision: "1", name: "Password", origin: .user,
              operations: [.init(id: "run", outputs: [.init(name: "password", type: .text, sensitive: sensitive, delivery: delivery)],
                                 execution: .init(runtime: .python, entry: "main.py"))])
    }

    private func run(_ manifest: GizmoManifestV2) async throws -> GizmoValueV2 {
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object(["main.py": .string("print('made one')\n")])]), sessionID: "mcp")
        return try await host.handle("gizmos.run", params: .object(["gizmoID": .string(manifest.id), "draftID": try XCTUnwrap(staged["draftID"])]), sessionID: "mcp")
    }

    /// Every file under the data root, read as bytes.
    private func filesHolding(_ needle: String, under root: URL) -> [String] {
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        var found: [String] = []
        while let url = enumerator?.nextObject() as? URL {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let data = try? Data(contentsOf: url), data.range(of: Data(needle.utf8)) != nil else { continue }
            found.append(url.path.replacingOccurrences(of: root.path + "/", with: ""))
        }
        return found
    }

    func testASensitiveOutputIsDeliveredAndLeavesNothingUnderTheDataRoot() async throws {
        let reply = try await run(generator())

        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"))
        XCTAssertEqual(pasteboard.string(forType: .string), secret, "delivered where its delivery says")
        let delivery = try XCTUnwrap(reply["deliveries"]?.arrayValue?.first)
        XCTAssertEqual(delivery["delivered"], .bool(true))
        XCTAssertEqual(delivery["bytes"], .number(Double(secret.utf8.count)), "the byte count is all the reply says of it")
        XCTAssertEqual(reply["artifacts"]?.arrayValue?.count, 0, "never an artifact")
        XCTAssertEqual(reply["run"]?["outputs"]?.objectValue?.count, 0, "never in the run's record")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(reply), as: UTF8.self).contains(secret), "the reply carries the value nowhere")
        XCTAssertEqual(platform.artifacts.artifacts, [])
        XCTAssertEqual(filesHolding(secret, under: directory), [], "nothing under the data root holds it")
        let listed = try await host.handle("artifacts.list", params: .object([:]), sessionID: "mcp")
        XCTAssertEqual(listed["total"], .number(0))

        // The fixture discriminates: the same output without sensitive is kept.
        let kept = try await run(generator(sensitive: false))
        XCTAssertEqual(kept["artifacts"]?.arrayValue?.count, 1)
        XCTAssertEqual(filesHolding(secret, under: directory).count, 1, "the artifact, and only it")
    }

    func testStagingRefusesASensitiveOutputNobodyWouldReceiveAndASensitiveInput() async throws {
        var manifest = generator(delivery: nil)
        XCTAssertThrowsError(try manifest.validate()) { error in
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.message, "output \"password\" is sensitive and has no delivery, so its value would reach nobody: it is kept nowhere, so give it delivery clipboard, notes, speak or replace")
        }
        manifest = generator()
        manifest.operations[0].inputs = [.init(name: "length", type: .number, sensitive: true)]
        XCTAssertThrowsError(try manifest.validate()) { error in
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.message, "sensitive belongs on an output port: an input is not kept unless retain says so")
        }
        XCTAssertNoThrow(try generator().validate(), "the fixture discriminates")
    }

    func testNoViewBindsASensitiveOutputAndNoStateActionSetsIt() async throws {
        var app = generator()
        app.experience = .app
        app.views = [.init(id: "shown", component: "text", bindings: ["content": .init(source: .output, operation: "run", name: "password")])]
        XCTAssertThrowsError(try app.validate()) { error in
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.path, "$.views.shown.bindings.content")
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.message, "Output \"password\" of operation \"run\" is sensitive, so no view shows it: it goes where its delivery says and nowhere else")
        }

        // A state action selects the run's one output into state; a
        // sensitive one is refused at the run, since the target is a path.
        app.views = [.init(id: "make", component: "button", actions: [.init(id: "go", event: "press", operation: "run", stateTarget: ["last"])])]
        app.state = .init(defaultValue: .object(["last": .string("")]))
        _ = try platform.packages.save(try platform.packages.stage(app, files: ["main.py": Data("print(1)\n".utf8)]).id)
        let instance = GizmoPlatform.installedInstanceID(gizmoID: app.id)
        do {
            _ = try await platform.run(gizmoID: app.id, scope: .init(capabilities: ["execution.trusted-local", "delivery.clipboard"]),
                                       instanceID: instance, stateTarget: ["last"])
            XCTFail("a sensitive output cannot land in state")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Output \"password\" of operation \"run\" is sensitive, so a state action cannot set it into state: it goes where its delivery says and nowhere else.")
        }
        XCTAssertEqual(try platform.states.state(instanceID: instance).value["last"], .string(""))
        XCTAssertEqual(filesHolding(secret, under: directory), [])
    }

    func testTheSchemaAndTheGuideSaySo() throws {
        let port = try XCTUnwrap(GizmoWireSchemaV2.value()["$defs"]?["GizmoPortV2"]?["properties"]?["sensitive"])
        XCTAssertEqual(port["type"], .string("boolean"))
        XCTAssertTrue(port["description"]?.stringValue?.contains("Outputs only") ?? false, port["description"]?.stringValue ?? "")
        let guide = GizmoComponentCatalog.authoringGuide
        for sentence in [
            "An output port with sensitive true is delivered and kept nowhere: declare a password, a token or a key so.",
            "It must carry a delivery (clipboard, notes, speak or replace), since that is the only place its value goes",
            "no view binds it and no state action sets it, both refused at staging",
        ] {
            XCTAssertTrue(guide.contains(sentence), sentence)
        }
    }
}
