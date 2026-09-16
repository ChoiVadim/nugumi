import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 8 N5: a prompt with a collection output failed with "The
/// prompt returned invalid structured outputs. The data couldn't be read",
/// which named neither the output nor the shape it wanted.
@MainActor
final class GizmoPromptOutputTests: XCTestCase {
    private struct Backend: LLMBackend {
        let response: String
        func complete(systemPrompt: String, userPrompt: String, images: [ImageInput], thinkingLevel: ThinkingLevel, onPartial: @escaping (String) -> Void) async throws -> String { response }
        func translate(_ text: String, images: [ImageInput], to targetLanguage: TranslationLanguage, mode: TranslationMode, composition: CompositionSettings?, thinkingLevel: ThinkingLevel, onPartial: @escaping (String) -> Void) async throws -> String { throw GizmoPlatformError.execution("Unexpected translate") }
        func ask(history: [AskGizmateTurn], question: String, image: ImageInput?, thinkingLevel: ThinkingLevel, onPartial: @escaping (String) -> Void) async throws -> AskGizmateResponse { throw GizmoPlatformError.execution("Unexpected ask") }
    }

    private func dates(_ type: GizmoDataTypeV2) -> GizmoManifestV2 {
        .init(id: "stranger.dates", revision: "1", name: "Dates", origin: .user,
              operations: [.init(id: "extract", inputs: [.init(name: "text", type: .text, acquisition: ["selection"])],
                                 outputs: [.init(name: "dates", type: type)],
                                 execution: .init(runtime: .prompt, instruction: "Find every date."))])
    }

    func testStagingRefusesAPromptOutputAModelCannotShapeAndSaysWhatToDo() {
        for type in [GizmoDataTypeV2.collection, .table, .annotations, .file, .image] {
            XCTAssertThrowsError(try GizmoComponentCatalog.validate(dates(type))) { error in
                XCTAssertEqual(error.localizedDescription, "output \"dates\" of prompt operation \"extract\" is a \(type.rawValue), and a prompt answers in text: a model writes text, markdown, a number, a boolean or a record (a JSON object whose fields the instruction names), not the wire shape a \(type.rawValue) needs. Declare \"dates\" as text or markdown, or as a record with its fields spelled in the instruction; or keep the prompt's text and add a python operation that turns it into the \(type.rawValue). Call gizmos_stage again.")
            }
        }
        for type in GizmoComponentCatalog.promptOutputTypes {
            XCTAssertNoThrow(try GizmoComponentCatalog.validate(dates(type)), type.rawValue)
        }
        // A python operation may return any of them.
        var python = dates(.collection)
        python.operations[0].execution = .init(runtime: .python, entry: "main.py")
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(python))
    }

    func testAShippedPromptWithARecordOutputStillStages() throws {
        let inbox = try XCTUnwrap(try GizmoExamples.packages().map(\.manifest).first { $0.operations.contains { $0.id == "summarize" && $0.execution.runtime == .prompt } })
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(inbox), "Reading Inbox's summarize returns markdown and a record")
    }

    func testAnAnswerThatIsNotTheObjectNamesTheOutputsAndWhatCameBack() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("prompt-output-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var manifest = dates(.record)
        manifest.operations[0].outputs.append(.init(name: "count", type: .number))
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        platform.promptExecutor = { context in
            try await GizmoPromptExecutor.execute(context, backend: Backend(response: "Here are the dates: 3 October."), thinking: .low)
        }
        do {
            _ = try await platform.run(gizmoID: manifest.id, operationID: "extract", inputs: ["text": .inline(.string("Fly on 3 October."))], scope: .init(sessionID: "mcp"))
            XCTFail("the run should fail")
        } catch {
            XCTAssertEqual(error.localizedDescription, "The prompt was asked for one JSON object with dates (record), count (number) and did not return one; it returned \"Here are the dates: 3 October.\". Spell that object in the instruction, for example {\"dates\": …, \"count\": …}, and run it again.")
        }
    }
}
