import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 8 N5: a prompt with a collection output failed with "The
/// prompt returned invalid structured outputs. The data couldn't be read",
/// which named neither the output nor the shape it wanted.
@MainActor
final class GizmoPromptOutputTests: XCTestCase {
    private final class Backend: LLMBackend {
        var responses: [String]
        var calls: [(system: String, user: String)] = []
        init(response: String) { responses = [response] }
        init(responses: [String]) { self.responses = responses }
        func complete(systemPrompt: String, userPrompt: String, images: [ImageInput], thinkingLevel: ThinkingLevel, onPartial: @escaping (String) -> Void) async throws -> String {
            calls.append((systemPrompt, userPrompt))
            return responses.count > 1 ? responses.removeFirst() : responses[0]
        }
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
                let message = error.localizedDescription
                XCTAssertTrue(message.hasPrefix("output \"dates\" of prompt operation \"extract\" is a \(type.rawValue), and a prompt answers in text"), message)
                XCTAssertTrue(message.contains("Either declare it {\"name\": \"dates\", \"type\": \"text\"}"), message)
                XCTAssertTrue(message.contains("make \"extract\" a python operation, execution {\"runtime\": \"python\", \"entry\": \"main.py\"}, whose script writes the \(type.rawValue) itself: {\"outputs\": {\"dates\": \(GizmoComponentCatalog.promptRefusedShapes[type]!)}}"), message)
                XCTAssertTrue(message.contains("Operations never chain, so a prompt's output cannot feed a python operation in the same run"), message)
                XCTAssertFalse(message.contains("turns it into"), "no single run can turn a prompt's text into it (tester1 round 9 N2)")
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

    func testEveryShapeTheRefusalShowsIsAValidValueOfItsType() throws {
        for (type, shape) in GizmoComponentCatalog.promptRefusedShapes {
            let value = try JSONDecoder().decode(GizmoValueV2.self, from: Data(shape.utf8))
            XCTAssertNoThrow(try value.validate(as: type, multiple: false, schema: nil), "\(type.rawValue): \(shape)")
        }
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
            XCTAssertEqual(error.localizedDescription, "The prompt was asked twice for one JSON object {\"dates\": <object>, \"count\": <number>} and did not return one; the second answer was not JSON: \"Here are the dates: 3 October.\". Say in the instruction what each output holds, or choose a model that follows it better in Settings › Models › Fast, and run it again.")
        }
    }

    /// tester1 round 10 N1: with one record output, gpt-oss:20b answered with
    /// the output contract's own port declarations most runs, because the
    /// contract was that array.
    func testAPromptAnswerThatEchoesTheContractIsAskedForAgainWithWhatWasWrong() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("prompt-output-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let manifest = GizmoManifestV2(id: "stranger.event", revision: "1", name: "Event", origin: .user,
            operations: [.init(id: "extract", inputs: [.init(name: "text", type: .text, acquisition: ["selection"])],
                               outputs: [.init(name: "event", type: .record)],
                               execution: .init(runtime: .prompt, instruction: "Read the event in the text. Return {\"event\": {\"title\": \"…\", \"where\": \"…\"}}."))])
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        let echo = #"[{"acquisition": [], "multiple": false, "name": "event", "required": true, "retain": false, "type": "record"}]"#
        let backend = Backend(responses: [echo, "```json\n{\"event\": {\"title\": \"Lunch\", \"where\": \"Cafe\"}}\n```"])
        platform.promptExecutor = { context in try await GizmoPromptExecutor.execute(context, backend: backend, thinking: .low) }
        let run = try await platform.run(gizmoID: manifest.id, operationID: "extract", inputs: ["text": .inline(.string("Lunch at Cafe."))], scope: .init(sessionID: "mcp"))
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["event"])), .object(["title": .string("Lunch"), "where": .string("Cafe")]))

        XCTAssertEqual(backend.calls.count, 2)
        let system = backend.calls[0].system
        XCTAssertTrue(system.contains("This is its shape, not its content"), system)
        XCTAssertTrue(system.contains("```\n{\"event\": <object>}\n```"), system)
        for field in ["acquisition", "retain", "required", "multiple"] {
            XCTAssertFalse(system.contains(field), "the contract shows the object to return, not the port's \(field)")
        }
        XCTAssertEqual(backend.calls[1].system, system)
        XCTAssertTrue(backend.calls[1].user.hasSuffix("Your previous answer was rejected: was an array, not one object keyed by output name. Answer again with only the JSON object."), backend.calls[1].user)
    }

    func testTheContractSpellsEachOutputsTypeAndAWrongTypeIsRetried() async throws {
        let ports: [GizmoPortV2] = [.init(name: "summary", type: .markdown), .init(name: "tags", type: .text, multiple: true),
                                    .init(name: "urgent", type: .boolean, required: false),
                                    .init(name: "target", type: .record, schema: .object(["type": .string("object"), "required": .array([.string("id")])]))]
        XCTAssertEqual(GizmoPromptExecutor.shape(ports), #"{"summary": <markdown string>, "tags": [<string>, …], "urgent": <true or false> (optional), "target": <object matching the JSON schema {"required":["id"],"type":"object"}>}"#)

        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("prompt-output-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var manifest = dates(.record)
        manifest.operations[0].outputs.append(.init(name: "count", type: .number))
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        let backend = Backend(responses: [#"{"dates": "3 October", "count": 1}"#, #"{"dates": {"first": "3 October"}, "count": 1}"#])
        platform.promptExecutor = { context in try await GizmoPromptExecutor.execute(context, backend: backend, thinking: .low) }
        let run = try await platform.run(gizmoID: manifest.id, operationID: "extract", inputs: ["text": .inline(.string("Fly on 3 October."))], scope: .init(sessionID: "mcp"))
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["count"])), .number(1))
        XCTAssertTrue(backend.calls[1].user.contains("rejected: has \"dates\" that is wrong: Expected record data but found a string."), backend.calls[1].user)
    }
}
