import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 19 N1: a 151,037-character page went whole to a slot whose
/// model holds 32,768 tokens. The fast slot failed with the model's raw
/// tool-call text as the error; the standard slot succeeded with an essay
/// that had no heading and no link, since Ollama drops the start of an
/// over-long prompt, the instruction first. An input past the slot model's
/// context is cut to fit before it is sent, the prompt says where, and the
/// reply says how much. Round 20 N5: the cut is of the longest text alone,
/// and every other input, a record's title and url included, goes whole
/// ahead of it.
@MainActor
final class GizmoPromptContextTests: XCTestCase {
    private final class Backend: LLMBackend {
        var responses: [String]
        var calls: [(system: String, user: String)] = []
        init(responses: [String]) { self.responses = responses }
        func complete(systemPrompt: String, userPrompt: String, images: [ImageInput], thinkingLevel: ThinkingLevel, onPartial: @escaping (String) -> Void) async throws -> String {
            calls.append((systemPrompt, userPrompt))
            return responses.count > 1 ? responses.removeFirst() : responses[0]
        }
        func translate(_ text: String, images: [ImageInput], to targetLanguage: TranslationLanguage, mode: TranslationMode, composition: CompositionSettings?, thinkingLevel: ThinkingLevel, onPartial: @escaping (String) -> Void) async throws -> String { throw GizmoPlatformError.execution("Unexpected translate") }
        func ask(history: [AskGizmateTurn], question: String, image: ImageInput?, thinkingLevel: ThinkingLevel, onPartial: @escaping (String) -> Void) async throws -> AskGizmateResponse { throw GizmoPlatformError.execution("Unexpected ask") }
    }

    private func host(contextTokens: Int, backend: Backend, in directory: URL) -> GizmoHostTools {
        let platform = GizmoPlatform(root: directory)
        platform.promptModel = { _ in .init(id: "gpt-oss:20b", name: "gpt-oss:20b", seesImages: false, thinking: .low, contextTokens: contextTokens) }
        platform.promptExecutor = { context in try await GizmoPromptExecutor.execute(context, backend: backend, thinking: .low, contextTokens: contextTokens) }
        return GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
    }

    func testAnInputPastTheContextIsCutAtAWordAndBothSidesSayWhere() throws {
        let system = String(repeating: "s", count: 1000)
        // 1,000 tokens: three quarters for the prompt at 3 characters a
        // token, less the 1,000 of the system prompt, is 1,250 characters.
        XCTAssertEqual(GizmoPromptExecutor.budget(beside: system, contextTokens: 1000), 1250)
        let short = String(repeating: "word ", count: 100)
        let whole = GizmoPromptExecutor.fit(short, name: "text", beside: system, contextTokens: 1000)
        XCTAssertEqual(whole.prompt, short)
        XCTAssertNil(whole.truncation)

        let long = String(repeating: "word ", count: 1000)
        let fitted = GizmoPromptExecutor.fit(long, name: "text", beside: system, contextTokens: 1000)
        let truncation = try XCTUnwrap(fitted.truncation)
        XCTAssertEqual(truncation.total, 5000)
        XCTAssertEqual(truncation.sent, 1049, "the first 1,050 characters, less the space they end on")
        XCTAssertLessThanOrEqual(fitted.prompt.count, 1250, "the marker fits the budget too")
        XCTAssertTrue(fitted.prompt.hasPrefix("word word"))
        XCTAssertTrue(fitted.prompt.hasSuffix("word\n\n" + truncation.marker), fitted.prompt.suffix(300).description)
        XCTAssertEqual(truncation.marker, "[Gizmate cut input \"text\" here: the first 1,049 characters of 5,000 were sent; the rest did not fit the model's context.]")
        XCTAssertEqual(truncation.warning, "input \"text\" truncated to 1,049 characters of 5,000: the rest did not fit the model's context of 1,000 tokens (3 characters a token, a quarter kept for the answer); every other input was sent whole, ahead of it, and the prompt ends with a line saying where the cut is.")

        // The tester's page on the tester's slot: 151,037 characters cut to
        // what 32K holds; 58,415 went whole, as it did.
        let table = GizmoPromptExecutor.dateTable(Date(), in: TimeZone(identifier: "Asia/Seoul")!)
        let instruction = table + "\n\nSummarize the page.\n\nReturn only the requested text."
        let page = String(repeating: "The history of the city begins with a river crossing. ", count: 2800)
        let cut = GizmoPromptExecutor.fit(page, name: "text", beside: instruction, contextTokens: 32_768)
        XCTAssertEqual(page.count, 151_200)
        XCTAssertNotNil(cut.truncation)
        XCTAssertLessThan(cut.prompt.count, 73_728 - instruction.count + 1)
        XCTAssertGreaterThan(cut.truncation?.sent ?? 0, 70_000)
        XCTAssertNil(GizmoPromptExecutor.fit(String(page.prefix(58_415)), name: "text", beside: instruction, contextTokens: 32_768).truncation)
    }

    /// The whole prompt is the one text when a plain-text prompt has one
    /// text input, as the Ring sends a selection; several inputs keep their
    /// layout, with a pointer where the cut text was and the text last.
    func testOnlyTheLongestTextIsCutAndTheOthersGoWholeAheadOfIt() throws {
        let system = String(repeating: "s", count: 1000)
        let long = String(repeating: "word ", count: 1000)
        let text = GizmoPortV2(name: "text", type: .text)
        let style = GizmoPortV2(name: "style", type: .text)
        let alone = GizmoPromptExecutor.fit(inputs: ["text": .string(long)], ports: [text], plainText: true, systemPrompt: system, contextTokens: 1000)
        XCTAssertTrue(alone.prompt.hasPrefix("word word"), "one text is the prompt, as before")
        XCTAssertEqual(alone.truncation?.name, "text")

        let two = GizmoPromptExecutor.fit(inputs: ["text": .string(long), "style": .string("formal")], ports: [text, style], plainText: true, systemPrompt: system, contextTokens: 1000)
        XCTAssertTrue(two.prompt.hasPrefix("text:\n(see text below)\n\nstyle:\nformal\n\ntext:\nword word"), two.prompt.prefix(120).description)
        XCTAssertTrue(two.prompt.hasSuffix(try XCTUnwrap(two.truncation).marker))
        XCTAssertLessThanOrEqual(two.prompt.count, 1250)
        XCTAssertEqual(two.truncation?.total, 5000)

        // Within the context, the layout is untouched and nothing is said.
        let fits = GizmoPromptExecutor.fit(inputs: ["text": .string("short"), "style": .string("formal")], ports: [text, style], plainText: true, systemPrompt: system, contextTokens: 1000)
        XCTAssertEqual(fits.prompt, "text:\nshort\n\nstyle:\nformal")
        XCTAssertNil(fits.truncation)
    }

    /// tester1 round 20 N5: the frontWindow record was encoded with sorted
    /// keys and cut as a whole, so title and url, sorted after a 151,037-
    /// character text, never reached the model, which wrote "[No URL
    /// provided]". The record goes first with its short fields whole, the
    /// text last under page.text, and the warning names it.
    func testACutRecordSendsItsTitleAndURLWholeAheadOfTheCutText() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("prompt-context-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let backend = Backend(responses: [#"{"note": {"heading": "History of the Vey Valley", "link": "https://en.wikipedia.org/wiki/Vey_Valley"}}"#])
        let host = host(contextTokens: 1000, backend: backend, in: directory)
        let manifest = GizmoManifestV2(id: "stranger.page-note", revision: "1", name: "Page summary note", origin: .user, operations: [
            .init(id: "run", inputs: [.init(name: "page", type: .record, acquisition: ["frontWindow"])], outputs: [.init(name: "note", type: .record)],
                  execution: .init(runtime: .prompt, instruction: "Summarize the page under its title, with its link.")),
        ])
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object([:])]), sessionID: "mcp")
        let text = String(repeating: "The history of the city begins with a river crossing. ", count: 200)
        let page: GizmoValueV2 = .object(["app": .string("Safari"), "bundleID": .string("com.apple.Safari"), "text": .string(text),
                                          "title": .string("History of the Vey Valley - Wikipedia"), "url": .string("https://en.wikipedia.org/wiki/Vey_Valley")])
        let reply = try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string(manifest.id), "draftID": try XCTUnwrap(staged["draftID"]),
            "inputs": .object(["page": .object(["kind": .string("inline"), "value": page])]),
        ]), sessionID: "mcp")
        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"))
        let prompt = try XCTUnwrap(backend.calls.first?.user)
        let title = try XCTUnwrap(prompt.range(of: "\"title\" : \"History of the Vey Valley - Wikipedia\""), prompt.prefix(400).description)
        let url = try XCTUnwrap(prompt.range(of: "\"url\" : \"https://en.wikipedia.org/wiki/Vey_Valley\""), prompt.prefix(400).description)
        let pointer = try XCTUnwrap(prompt.range(of: "\"text\" : \"(see page.text below)\""), prompt.prefix(400).description)
        let section = try XCTUnwrap(prompt.range(of: "}\n}\n\npage.text:\nThe history of the city"), prompt.prefix(400).description)
        XCTAssertLessThan(title.lowerBound, section.lowerBound, "the title is ahead of the cut text")
        XCTAssertLessThan(url.lowerBound, section.lowerBound, "the url is ahead of the cut text")
        XCTAssertLessThan(pointer.lowerBound, section.lowerBound)
        let marker = "were sent; the rest did not fit the model's context.]"
        XCTAssertTrue(prompt.hasSuffix(marker), prompt.suffix(200).description)
        XCTAssertTrue(prompt.contains("\n\n[Gizmate cut input \"page.text\" here: the first "), prompt.suffix(200).description)
        XCTAssertLessThanOrEqual(prompt.count, GizmoPromptExecutor.budget(beside: backend.calls[0].system, contextTokens: 1000))
        let warnings = try XCTUnwrap(reply["warnings"]?.arrayValue)
        XCTAssertEqual(warnings.count, 1)
        let warning = try XCTUnwrap(warnings[0].stringValue)
        XCTAssertTrue(warning.hasPrefix("input \"page.text\" truncated to "), warning)
        XCTAssertTrue(warning.contains(" characters of 10,800: the rest did not fit the model's context of 1,000 tokens (3 characters a token, a quarter kept for the answer); every other input was sent whole, ahead of it, and the prompt ends with a line saying where the cut is."), warning)
    }

    /// Both calls of a retried prompt get the cut prompt, the artifact is the
    /// answer, and the reply carries the warning beside the model's context.
    func testARunSendsTheCutPromptToEveryCallAndTheReplyWarns() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("prompt-context-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let backend = Backend(responses: ["not json", #"{"summary": {"text": "A river crossing."}}"#])
        let host = host(contextTokens: 1000, backend: backend, in: directory)
        let manifest = GizmoManifestV2(id: "stranger.summary", revision: "1", name: "Page summary", origin: .user, operations: [
            .init(id: "run", inputs: [.init(name: "text", type: .text)], outputs: [.init(name: "summary", type: .record)],
                  execution: .init(runtime: .prompt, instruction: "Summarize the page.")),
        ])
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object([:])]), sessionID: "mcp")
        let page = String(repeating: "The history of the city begins with a river crossing. ", count: 200)
        let reply = try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string(manifest.id), "draftID": try XCTUnwrap(staged["draftID"]),
            "inputs": .object(["text": .object(["kind": .string("inline"), "value": .string(page)])]),
        ]), sessionID: "mcp")
        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"))
        XCTAssertEqual(backend.calls.count, 2, "the first answer was not JSON")
        let marker = "were sent; the rest did not fit the model's context.]"
        // A record output sends the inputs as a JSON object; the cut text
        // leaves it a pointer and follows it under its name.
        XCTAssertTrue(backend.calls[0].user.hasPrefix("{\n  \"text\" : \"(see text below)\"\n}\n\ntext:\nThe history of the city"), backend.calls[0].user.prefix(120).description)
        XCTAssertTrue(backend.calls[0].user.contains(marker), backend.calls[0].user.suffix(200).description)
        XCTAssertTrue(backend.calls[1].user.contains(marker + "\n\nYour previous answer was rejected"), "the retry carries the same cut prompt")
        XCTAssertLessThan(backend.calls[0].user.count, page.count)
        let warnings = try XCTUnwrap(reply["warnings"]?.arrayValue)
        XCTAssertEqual(warnings.count, 1)
        XCTAssertTrue(warnings[0].stringValue?.hasPrefix("input \"text\" truncated to ") == true, warnings[0].stringValue ?? "")
        XCTAssertTrue(warnings[0].stringValue?.contains(" characters of 10,800: the rest did not fit the model's context of 1,000 tokens") == true, warnings[0].stringValue ?? "")
        XCTAssertEqual(reply["model"]?["contextTokens"], .number(1000))
        XCTAssertEqual(reply["model"]?["id"], .string("gpt-oss:20b"))

        // Within the context, nothing is cut and nothing is said.
        let fits = try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string(manifest.id), "draftID": try XCTUnwrap(staged["draftID"]),
            "inputs": .object(["text": .object(["kind": .string("inline"), "value": .string("A short page.")])]),
        ]), sessionID: "mcp")
        XCTAssertNil(fits["warnings"])
        XCTAssertEqual(backend.calls.last?.user, "{\n  \"text\" : \"A short page.\"\n}")
    }

    /// The catalog knows a context window or the backend's default: Ollama
    /// loads a model with its own 32K whatever the model's maximum, the
    /// cloud models take 128K or more, and Claude Code's take 200K.
    func testEveryModelHasAContextToBudgetOnAndTheGuideSaysWhatTheCutIs() {
        XCTAssertEqual(LLMModel.option(id: "gpt-oss:20b").contextWindow, 32_768)
        XCTAssertEqual(LLMModel.option(id: "gemma4").contextWindow, 32_768)
        XCTAssertEqual(LLMModel.option(id: "claude-code/claude-sonnet-4-6").contextWindow, 200_000)
        XCTAssertEqual(BackendKind.cloud(.openAI).defaultContextTokens, 128_000)
        XCTAssertEqual(GizmoPromptExecutor.defaultContextTokens, BackendKind.ollama(requiresAccount: false).defaultContextTokens)
        XCTAssertEqual(GizmoPromptModel(id: "m", name: "m", seesImages: false, thinking: .low).contextTokens, 32_768, "a model nobody sized is budgeted as Ollama's")
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("An input longer than the slot's model holds is never sent whole: the longest text among the inputs (a text port's value, or one field of a record, a frontWindow record's text) is cut to fit the model's context (contextTokens, 3 characters a token, a quarter kept for the answer) less the instruction and the other inputs, which are sent whole ahead of it (the record's title and url reach the model whatever its text's length), the prompt ends with a line saying where the cut is, and the reply's warnings says input \"page.text\" truncated to N characters of M"), guide)
        XCTAssertTrue(guide.contains("a request that must see a whole long page names a slot whose model holds it (options.models in settings_inspect gives each model's contextTokens)"), guide)
        XCTAssertTrue(MCPInstructions.text.contains("options.models gives each model's id, name, provider, ready, vision, contextTokens"), MCPInstructions.text)
        let run = MCPToolCatalog.tools.first { $0.method == "gizmos.run" }
        XCTAssertTrue(run?.description.contains("warnings when its input was cut to fit that context") == true, run?.description ?? "")
    }
}
