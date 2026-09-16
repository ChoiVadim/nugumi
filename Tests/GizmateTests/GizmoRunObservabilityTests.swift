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
            case .fast: .init(id: "gemma4", name: "Gemma 4 (gemma4)", seesImages: true, thinking: .low, contextTokens: 32_768)
            case .standard: nil
            case .deep: .init(id: "gpt-oss:20b", name: "gpt-oss:20b", seesImages: false, thinking: .high, contextTokens: 32_768)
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
        XCTAssertEqual(deep["model"], .object(["slot": .string("deep"), "id": .string("gpt-oss:20b"), "thinking": .string("high"), "contextTokens": .number(32_768)]))
        XCTAssertNil(deep["warnings"], "nothing was cut")
        let fast = try await preview(prompt("stranger.fast", model: nil), inputs: [:])
        XCTAssertEqual(fast["model"], .object(["slot": .string("fast"), "id": .string("gemma4"), "thinking": .string("low"), "contextTokens": .number(32_768)]), "fast when none is named")
        let unset = try await preview(prompt("stranger.unset", model: "standard"), inputs: [:])
        XCTAssertEqual(unset["model"], .object(["slot": .string("standard")]), "the slot alone where no model is configured")
        platform.pythonExecutor = { _ in .init(outputs: ["result": .string("hi")]) }
        let python = try await preview(script("stranger.py"), inputs: [:])
        XCTAssertNil(python["model"], "a script runs on no model")
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("gizmos_run's reply names what a prompt ran on, model {slot, id, thinking, contextTokens}"))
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

        // A script with no outputs is confirmed by name: its stdout is its logs.
        platform.pythonExecutor = { _ in .init(outputs: [:], logs: "done\n") }
        var script = script("stranger.silent")
        script.operations[0].outputs = []
        let scripted = try await preview(script, inputs: [:])
        XCTAssertEqual(scripted["confirmation"], .object(["text": .string("Script — done")]), "a script's stdout is its logs, not a confirmation")
        XCTAssertEqual(scripted["logs"], .string("done\n"))
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("Over MCP the reply of a run that declares no outputs carries confirmation: the same line as text, beside what the action recorded"))
    }

    /// tester1 round 19 N3: an Icelandic sentence was read by Samantha,
    /// en-US, and the reply said delivered. A speak whose language no
    /// installed voice speaks delivers nothing: over MCP its deliveries
    /// entry and its confirmation say why, and the Ring's line is the same.
    func testASpeakWithNoVoiceForTheLanguageIsNotDeliveredAndSaysWhy() async throws {
        let reason = SpeechOut.noVoiceReason("is")
        let headline = "no voice installed for Icelandic (is), so the text was not read"
        platform.nativeExecutors["delivery.speak"] = { context in
            GizmoNativeExecutors.undelivered(try GizmoNativeExecutors.deliveryText(context), reason: reason, context: context,
                                             receipt: ["engine": .string("macOS"), "language": .string("is"), "rate": .number(0.5)])
        }
        let reader = GizmoManifestV2(id: "stranger.icelandic", revision: "1", name: "Read aloud", origin: .user, operations: [
            .init(id: "run", inputs: [.init(name: "text", type: .text, acquisition: ["clipboard"])],
                  execution: .init(runtime: .native, capability: "delivery.speak"), capabilities: ["delivery.speak"]),
        ])
        let reply = try await preview(reader, inputs: ["text": .string("Fundurinn byrjar klukkan þrjú í dag.")])
        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"), "not read is not failed")
        XCTAssertEqual(reply["deliveries"], .array([.object(["delivery": .string("speak"), "delivered": .bool(false), "reason": .string(reason),
                                                             "engine": .string("macOS"), "language": .string("is"), "rate": .number(0.5)])]))
        XCTAssertEqual(reply["confirmation"]?["text"], .string(headline))
        let run = try XCTUnwrap(platform.runs.runs.first { $0.gizmoID == "stranger.icelandic" })
        XCTAssertEqual(GizmateApp.gizmoActionConfirmation(reader, run: run, logs: platform.logs[run.id]), headline, "the line the Ring toasts")

        // An output's speak delivery says the same, and the Ring's toast carries it.
        platform.pythonExecutor = { _ in .init(outputs: ["said": .string("Fundurinn byrjar klukkan þrjú í dag.")]) }
        let speaker = GizmoManifestV2(id: "stranger.speaker", revision: "1", name: "Speaker", origin: .user, operations: [
            .init(id: "run", outputs: [.init(name: "said", type: .text, delivery: .speak)], execution: .init(runtime: .python, entry: "main.py")),
        ])
        let spoken = try await preview(speaker, inputs: [:])
        let entry = try XCTUnwrap(spoken["deliveries"]?.arrayValue?.first)
        XCTAssertEqual(entry["delivered"], .bool(false))
        XCTAssertEqual(entry["output"], .string("said"))
        XCTAssertEqual(entry["reason"], .string(reason))
        let speakerRun = try XCTUnwrap(platform.runs.runs.first { $0.gizmoID == "stranger.speaker" })
        XCTAssertEqual(GizmateApp.gizmoDeliveryToast(speaker, run: speakerRun, deliveries: platform.deliveries[speakerRun.id] ?? []), "Speaker — " + headline)
    }

    /// tester1 round 19, D6: a speak from the clipboard that declares no
    /// outputs answered artifacts, deliveries and run, and no confirmation,
    /// though the guide says every run that declares no outputs carries one.
    func testADeliveryWithNoOutputsConfirmsWhatItDeliveredAsTheRingDoes() async throws {
        platform.nativeExecutors["delivery.speak"] = { context in
            GizmoNativeExecutors.delivered(try GizmoNativeExecutors.deliveryText(context), context: context, receipt: [
                "engine": .string("macOS"), "voice": .string("Thomas"), "voiceLanguage": .string("fr-FR"), "language": .string("fr"), "rate": .number(0.5),
            ])
        }
        func deliverer(_ id: String, _ capability: String) -> GizmoManifestV2 {
            .init(id: id, revision: "1", name: "Read aloud", origin: .user, operations: [
                .init(id: "run", inputs: [.init(name: "text", type: .text, acquisition: ["clipboard"])],
                      execution: .init(runtime: .native, capability: capability), capabilities: [capability]),
            ])
        }
        let french = "Bonjour à tous, je voudrais vous parler de notre nouveau projet aujourd'hui."
        let spoken = try await preview(deliverer("stranger.speak", "delivery.speak"), inputs: ["text": .string(french)])
        XCTAssertEqual(spoken["confirmation"], .object([
            "text": .string("Spoke 12 words in French with Thomas."),
            "engine": .string("macOS"), "voice": .string("Thomas"), "voiceLanguage": .string("fr-FR"), "language": .string("fr"), "rate": .number(0.5),
        ]))
        XCTAssertEqual(spoken["deliveries"]?.arrayValue?.count, 1, "the deliveries entry stays")
        let run = try XCTUnwrap(platform.runs.runs.first { $0.gizmoID == "stranger.speak" })
        XCTAssertEqual(GizmateApp.gizmoActionConfirmation(deliverer("stranger.speak", "delivery.speak"), run: run, logs: platform.logs[run.id]),
                       "Spoke 12 words in French with Thomas.", "the line the Ring toasts for that run")

        platform.nativeExecutors["delivery.notes"] = { context in
            GizmoNativeExecutors.delivered(try GizmoNativeExecutors.deliveryText(context), context: context, receipt: ["noteID": .string("NOTE-9")])
        }
        let noted = try await preview(deliverer("stranger.note", "delivery.notes"), inputs: ["text": .string("remember")])
        XCTAssertEqual(noted["confirmation"], .object(["text": .string("Saved a note titled Read aloud."), "noteID": .string("NOTE-9")]))

        // A replace over MCP types nothing, and its confirmation says why rather than that it replaced.
        let skipped = try await preview(deliverer("stranger.replace", "delivery.replace"), inputs: ["text": .string("typed")])
        XCTAssertEqual(skipped["confirmation"], .object(["text": .string("A run over MCP has no selection to type over. From the Ring or a shortcut this operation replaces the selection the run started from.")]))

        // A reveal names what it showed; the path is where the person keeps it.
        platform.nativeExecutors["delivery.reveal"] = { context in try GizmoNativeExecutors.reveal(context) { _ in } }
        let revealer = GizmoManifestV2(id: "stranger.reveal", revision: "1", name: "Show", origin: .user, operations: [
            .init(id: "run", inputs: [.init(name: "file", type: .text)], execution: .init(runtime: .native, capability: "delivery.reveal"), capabilities: ["delivery.reveal"]),
        ])
        let revealed = try await preview(revealer, inputs: ["file": .string(directory.path)])
        XCTAssertEqual(revealed["confirmation"], .object(["text": .string("Showed \(directory.path) in Finder."), "path": .string(directory.path)]))

        // An output that carries the delivery is the result already: no confirmation.
        var copied = deliverer("stranger.speak2", "delivery.speak")
        copied.operations[0].outputs = [.init(name: "text", type: .text)]
        let echoed = try await preview(copied, inputs: ["text": .string(french)])
        XCTAssertNil(echoed["confirmation"])
    }

    func testEachDeliverySaysWhatItDidInOneLine() {
        func line(_ capability: String, _ text: String, _ receipt: [String: GizmoValueV2] = [:]) -> String {
            GizmoNativeExecutors.deliveryLine(capability, text: text, name: "Clip tool", receipt: receipt)
        }
        XCTAssertEqual(line("delivery.speak", "고마워요 정말", ["engine": .string("macOS"), "voice": .string("Yuna"), "language": .string("ko")]), "Spoke 2 words in Korean with Yuna.")
        XCTAssertEqual(line("delivery.speak", "Hi", ["engine": .string("OpenAI"), "voice": .string("alloy")]), "Spoke 1 word with OpenAI's alloy voice.")
        XCTAssertEqual(line("delivery.speak", "Hi there"), "Spoke 2 words.")
        XCTAssertEqual(line("delivery.clipboard", "a"), "Copied 1 character to the clipboard.")
        XCTAssertEqual(line("delivery.clipboard", "안녕하세요"), "Copied 5 characters to the clipboard.")
        XCTAssertEqual(line("delivery.notes", "x"), "Saved a note titled Clip tool.")
        XCTAssertEqual(line("delivery.notification", "x", ["title": .string("Stand up")]), "Showed a notification titled Stand up.")
        XCTAssertEqual(line("delivery.replace", "fixed"), "Replaced the selection with 5 characters.")
        XCTAssertEqual(line("system.open", "x"), "", "an action that is no delivery logs its own line")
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
