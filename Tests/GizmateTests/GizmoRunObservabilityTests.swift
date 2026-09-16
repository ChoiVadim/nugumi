import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 6 N8 and N9: a run over MCP said "succeeded" and nothing
/// else. A script's print was readable only when the script failed, and
/// whether a note was saved could not be checked at all.
@MainActor
final class GizmoRunObservabilityTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-observe-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory)
        host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func preview(_ manifest: GizmoManifestV2, inputs: [String: GizmoValueV2]) async throws -> GizmoValueV2 {
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object(["main.py": .string("print('hi')")])]), sessionID: "mcp")
        return try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string(manifest.id), "draftID": try XCTUnwrap(staged["draftID"]),
            "inputs": .object(inputs.mapValues { .object(["kind": .string("inline"), "value": $0]) }),
        ]), sessionID: "mcp")
    }

    private func script(_ id: String) -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: "Script", origin: .user, operations: [
            .init(id: "run", outputs: [.init(name: "result", type: .text)], execution: .init(runtime: .python, entry: "main.py")),
        ])
    }

    func testAPythonRunsReplyCarriesTheTailOfItsLogs() async throws {
        var printed = "granted: False, error: None\n"
        platform.pythonExecutor = { _ in .init(outputs: ["result": .string("No access")], logs: printed) }
        let short = try await preview(script("stranger.events"), inputs: [:])
        XCTAssertEqual(short["logs"], .string("granted: False, error: None\n"))
        XCTAssertNil(short["logsCut"])

        // The last 4 KB, never cut inside a character, and said to be cut.
        printed = String(repeating: "early line\n", count: 1000) + String(repeating: "й", count: 3000) + "\nlast line"
        let long = try await preview(script("stranger.events2"), inputs: [:])
        let logs = try XCTUnwrap(long["logs"]?.stringValue)
        XCTAssertTrue(logs.hasSuffix("й\nlast line"))
        XCTAssertFalse(logs.contains("early line"))
        XCTAssertLessThanOrEqual(logs.utf8.count, 4096)
        XCTAssertGreaterThan(logs.utf8.count, 4090)
        XCTAssertEqual(long["logsCut"], .string("logs is only the last 4 KB of what the script wrote to stdout and stderr; the part before it was cut."))

        // A script that printed nothing says so; a prompt has no logs to report.
        printed = ""
        let quiet = try await preview(script("stranger.quiet"), inputs: [:])
        XCTAssertEqual(quiet["logs"], .string(""))
        platform.promptExecutor = { _ in .init(outputs: ["result": .string("ok")]) }
        let prompt = GizmoManifestV2(id: "stranger.prompt", revision: "1", name: "Prompt", origin: .user, operations: [
            .init(id: "run", outputs: [.init(name: "result", type: .text)], execution: .init(runtime: .prompt, instruction: "Say ok")),
        ])
        let prompted = try await preview(prompt, inputs: [:])
        XCTAssertNil(prompted["logs"])
    }

    /// tester1 round 16 N11: standard and deep answered one instruction
    /// differently, and neither the run nor the reply said which model each
    /// slot was, so the agent read Ollama's loaded model to find out.
    func testAPromptRunsReplyNamesTheSlotAndModelItRanOn() async throws {
        platform.promptModel = { tier in
            switch tier {
            case .fast: .init(id: "gemma4", name: "Gemma 4 (gemma4)", seesImages: true, thinking: .low)
            case .standard: nil
            case .deep: .init(id: "gpt-oss:20b", name: "gpt-oss:20b", seesImages: false, thinking: .high)
            }
        }
        platform.promptExecutor = { _ in .init(outputs: ["result": .string("ok")]) }
        func prompt(_ id: String, model: String?) -> GizmoManifestV2 {
            .init(id: id, revision: "1", name: "Prompt", origin: .user, operations: [
                .init(id: "run", outputs: [.init(name: "result", type: .text)],
                      execution: .init(runtime: .prompt, instruction: "Say ok", config: model.map { ["model": .string($0)] } ?? [:])),
            ])
        }
        let deep = try await preview(prompt("stranger.deep", model: "deep"), inputs: [:])
        XCTAssertEqual(deep["model"], .object(["slot": .string("deep"), "id": .string("gpt-oss:20b"), "thinking": .string("high")]))
        let fast = try await preview(prompt("stranger.fast", model: nil), inputs: [:])
        XCTAssertEqual(fast["model"], .object(["slot": .string("fast"), "id": .string("gemma4"), "thinking": .string("low")]), "fast when none is named")
        let unset = try await preview(prompt("stranger.unset", model: "standard"), inputs: [:])
        XCTAssertEqual(unset["model"], .object(["slot": .string("standard")]), "the slot alone where no model is configured")
        platform.pythonExecutor = { _ in .init(outputs: ["result": .string("hi")]) }
        let python = try await preview(script("stranger.py"), inputs: [:])
        XCTAssertNil(python["model"], "a script runs on no model")
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("gizmos_run's reply names what a prompt ran on, model {slot, id, thinking}"))
    }

    /// tester1 round 17 N9: a system.open tool that declares no outputs, as
    /// the guide now asks, confirmed on the Ring but answered artifacts: []
    /// over MCP, so an agent's preview could not see what opened or where.
    func testANativeActionWithNoOutputsConfirmsInTheReplyAsTheRingDoes() async throws {
        var logged = "Opened https://example.com/ in Safari."
        platform.nativeExecutors["system.open"] = { _ in
            .init(outputs: [:], logs: logged, receipt: ["url": .string("https://example.com/"), "app": .string("Safari")])
        }
        func opener(_ id: String, outputs: [GizmoPortV2] = []) -> GizmoManifestV2 {
            .init(id: id, revision: "1", name: "Open link", origin: .user, operations: [
                .init(id: "run", inputs: [.init(name: "target", type: .text)], outputs: outputs,
                      execution: .init(runtime: .native, capability: "system.open"), capabilities: ["system.open"]),
            ])
        }
        let silent = try await preview(opener("stranger.open"), inputs: ["target": .string("https://example.com/")])
        XCTAssertEqual(silent["confirmation"], .object(["text": .string("Opened https://example.com/ in Safari."), "url": .string("https://example.com/"), "app": .string("Safari")]))
        XCTAssertEqual(silent["artifacts"], .array([]))
        XCTAssertNil(silent["deliveries"])
        // The same line the Ring toasts for that run.
        let run = try XCTUnwrap(platform.runs.runs.first { $0.gizmoID == "stranger.open" })
        XCTAssertEqual(GizmateApp.gizmoActionConfirmation(opener("stranger.open"), run: run, logs: platform.logs[run.id]), "Opened https://example.com/ in Safari.")

        // A declared text output is the line already, as an artifact.
        platform.nativeExecutors["system.open"] = { _ in
            .init(outputs: ["text": .string(logged)], logs: logged, receipt: ["url": .string("https://example.com/"), "app": .string("Safari")])
        }
        let spoken = try await preview(opener("stranger.open2", outputs: [.init(name: "text", type: .text)]), inputs: ["target": .string("https://example.com/")])
        XCTAssertNil(spoken["confirmation"])
        XCTAssertEqual(spoken["artifacts"]?.arrayValue?.count, 1)

        // An action that logged nothing is confirmed as done, by name.
        logged = ""
        platform.nativeExecutors["system.open"] = { _ in .init(outputs: [:], receipt: ["url": .string("https://example.com/")]) }
        let quiet = try await preview(opener("stranger.open3"), inputs: ["target": .string("https://example.com/")])
        XCTAssertEqual(quiet["confirmation"], .object(["text": .string("Open link — done"), "url": .string("https://example.com/")]))

        // A delivery with no outputs reports under deliveries, as before, and a script has logs.
        platform.nativeExecutors["delivery.notes"] = { context in
            GizmoNativeExecutors.delivered(try GizmoNativeExecutors.deliveryText(context), context: context, receipt: ["noteID": .string("NOTE-9")])
        }
        let noted = GizmoManifestV2(id: "stranger.note", revision: "1", name: "Note", origin: .user, operations: [
            .init(id: "save", inputs: [.init(name: "text", type: .text)], execution: .init(runtime: .native, capability: "delivery.notes"), capabilities: ["delivery.notes"]),
        ])
        let delivered = try await preview(noted, inputs: ["text": .string("remember")])
        XCTAssertNil(delivered["confirmation"])
        XCTAssertEqual(delivered["deliveries"]?.arrayValue?.count, 1)
        platform.pythonExecutor = { _ in .init(outputs: [:], logs: "done\n") }
        var script = script("stranger.silent")
        script.operations[0].outputs = []
        let scripted = try await preview(script, inputs: [:])
        XCTAssertNil(scripted["confirmation"], "a script's stdout is its logs, not a confirmation")
        XCTAssertEqual(scripted["logs"], .string("done\n"))
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("Over MCP the reply of a run that declares no outputs carries confirmation: the same line as text, beside what the action recorded"))
    }

    func testEveryDeliveryReportsWhatItDidInTheSameShape() async throws {
        var saved: [String] = []
        platform.nativeExecutors["delivery.notes"] = { context in
            saved.append(try GizmoNativeExecutors.deliveryText(context))
            return GizmoNativeExecutors.delivered(saved.last!, context: context, receipt: ["noteID": .string("NOTE-\(saved.count)")])
        }

        // A native delivery operation had no deliveries entry at all (request 9).
        let dictated = GizmoManifestV2(id: "stranger.dictate", revision: "1", name: "Dictated Note", origin: .user, operations: [
            .init(id: "save", inputs: [.init(name: "text", type: .text, acquisition: ["dictation"])], outputs: [.init(name: "text", type: .text)],
                  execution: .init(runtime: .native, capability: "delivery.notes"), capabilities: ["delivery.notes"]),
        ])
        let native = try await preview(dictated, inputs: ["text": .string("call the dentist")])
        XCTAssertEqual(native["deliveries"], .array([.object(["delivery": .string("notes"), "delivered": .bool(true), "noteID": .string("NOTE-1")])]))

        // An output's delivery names its port beside the same detail.
        platform.pythonExecutor = { _ in .init(outputs: ["ended": .string("Pomodoro ended")]) }
        let timer = GizmoManifestV2(id: "stranger.timer", revision: "1", name: "Pomodoro", origin: .user, operations: [
            .init(id: "tick", outputs: [.init(name: "ended", type: .text, delivery: .notes)], execution: .init(runtime: .python, entry: "main.py")),
        ])
        let delivered = try await preview(timer, inputs: [:])
        XCTAssertEqual(delivered["deliveries"], .array([.object(["output": .string("ended"), "delivery": .string("notes"), "delivered": .bool(true), "noteID": .string("NOTE-2")])]))
        XCTAssertEqual(saved, ["call the dentist", "Pomodoro ended"])

        // A native replace over MCP is skipped and says why, as an output's replace does.
        let replace = GizmoManifestV2(id: "stranger.replace", revision: "1", name: "Replace", origin: .user, operations: [
            .init(id: "run", inputs: [.init(name: "text", type: .text)], execution: .init(runtime: .native, capability: "delivery.replace"), capabilities: ["delivery.replace"]),
        ])
        let skipped = try await preview(replace, inputs: ["text": .string("typed")])
        XCTAssertEqual(skipped["deliveries"], .array([.object(["delivery": .string("replace"), "delivered": .bool(false),
            "reason": .string("A run over MCP has no selection to type over. From the Ring or a shortcut this operation replaces the selection the run started from.")])]))
    }
}
