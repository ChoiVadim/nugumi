import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 19 N1: a 151,037-character page went whole to a slot whose
/// model holds 32,768 tokens. The fast slot failed with the model's raw
/// tool-call text as the error; the standard slot succeeded with an essay
/// that had no heading and no link, since Ollama drops the start of an
/// over-long prompt, the instruction first. An input past the slot model's
/// context is cut to fit before it is sent, the prompt says where, and the
/// reply says how much.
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

    func testAnInputPastTheContextIsCutAtAWordAndBothSidesSayWhere() throws {
        let system = String(repeating: "s", count: 1000)
        // 1,000 tokens: three quarters for the prompt at 3 characters a
        // token, less the 1,000 of the system prompt, is 1,250 characters.
        let short = String(repeating: "word ", count: 100)
        let whole = GizmoPromptExecutor.fit(short, systemPrompt: system, contextTokens: 1000)
        XCTAssertEqual(whole.prompt, short)
        XCTAssertNil(whole.truncation)

        let long = String(repeating: "word ", count: 1000)
        let fitted = GizmoPromptExecutor.fit(long, systemPrompt: system, contextTokens: 1000)
        let truncation = try XCTUnwrap(fitted.truncation)
        XCTAssertEqual(truncation.total, 5000)
        XCTAssertEqual(truncation.sent, 1049, "the first 1,050 characters, less the space they end on")
        XCTAssertLessThanOrEqual(fitted.prompt.count, 1250, "the marker fits the budget too")
        XCTAssertTrue(fitted.prompt.hasPrefix("word word"))
        XCTAssertTrue(fitted.prompt.hasSuffix("word\n\n" + truncation.marker), fitted.prompt.suffix(300).description)
        XCTAssertEqual(truncation.marker, "[Gizmate cut the input here: the first 1,049 characters of 5,000 were sent; the rest did not fit the model's context.]")
        XCTAssertEqual(truncation.warning, "input truncated to 1,049 characters of 5,000: the rest did not fit the model's context of 1,000 tokens (3 characters a token, a quarter kept for the answer); the prompt ends with a line saying where the cut is.")

        // The tester's page on the tester's slot: 151,037 characters cut to
        // what 32K holds; 58,415 went whole, as it did.
        let table = GizmoPromptExecutor.dateTable(Date(), in: TimeZone(identifier: "Asia/Seoul")!)
        let instruction = table + "\n\nSummarize the page.\n\nReturn only the requested text."
        let page = String(repeating: "The history of the city begins with a river crossing. ", count: 2800)
        let cut = GizmoPromptExecutor.fit(page, systemPrompt: instruction, contextTokens: 32_768)
        XCTAssertEqual(page.count, 151_200)
        XCTAssertNotNil(cut.truncation)
        XCTAssertLessThan(cut.prompt.count, 73_728 - instruction.count + 1)
        XCTAssertGreaterThan(cut.truncation?.sent ?? 0, 70_000)
        XCTAssertNil(GizmoPromptExecutor.fit(String(page.prefix(58_415)), systemPrompt: instruction, contextTokens: 32_768).truncation)
    }

    /// Both calls of a retried prompt get the cut prompt, the artifact is the
    /// answer, and the reply carries the warning beside the model's context.
    func testARunSendsTheCutPromptToEveryCallAndTheReplyWarns() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("prompt-context-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        let backend = Backend(responses: ["not json", #"{"summary": {"text": "A river crossing."}}"#])
        platform.promptModel = { _ in .init(id: "gpt-oss:20b", name: "gpt-oss:20b", seesImages: false, thinking: .low, contextTokens: 1000) }
        platform.promptExecutor = { context in try await GizmoPromptExecutor.execute(context, backend: backend, thinking: .low, contextTokens: 1000) }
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
        XCTAssertTrue(backend.calls[0].user.contains(marker), backend.calls[0].user.suffix(200).description)
        XCTAssertTrue(backend.calls[1].user.contains(marker + "\n\nYour previous answer was rejected"), "the retry carries the same cut prompt")
        XCTAssertLessThan(backend.calls[0].user.count, page.count)
        let warnings = try XCTUnwrap(reply["warnings"]?.arrayValue)
        XCTAssertEqual(warnings.count, 1)
        XCTAssertTrue(warnings[0].stringValue?.hasPrefix("input truncated to ") == true, warnings[0].stringValue ?? "")
        // A record output sends the inputs as a JSON object, so the count is of that text.
        XCTAssertTrue(warnings[0].stringValue?.contains(" characters of 10,817: the rest did not fit the model's context of 1,000 tokens") == true, warnings[0].stringValue ?? "")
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
        XCTAssertTrue(guide.contains("An input longer than the slot's model holds is never sent whole: it is cut to fit the model's context (contextTokens, 3 characters a token, a quarter kept for the answer) less the instruction, the prompt ends with a line saying where the cut is, and the reply's warnings says input truncated to N characters of M"), guide)
        XCTAssertTrue(guide.contains("a request that must see a whole long page names a slot whose model holds it (options.models in settings_inspect gives each model's contextTokens)"), guide)
        XCTAssertTrue(MCPInstructions.text.contains("options.models gives each model's id, name, provider, ready, vision, contextTokens"), MCPInstructions.text)
        let run = MCPToolCatalog.tools.first { $0.method == "gizmos.run" }
        XCTAssertTrue(run?.description.contains("warnings when its input was cut to fit that context") == true, run?.description ?? "")
    }
}
