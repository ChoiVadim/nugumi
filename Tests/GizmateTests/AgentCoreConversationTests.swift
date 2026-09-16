import XCTest
import GizmateToolAgentCore
@testable import Gizmate

@MainActor
final class AgentCoreConversationTests: XCTestCase {
    func testChatConfigurationPersistsIndependentlyAndSurvivesClear() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let initial = AgentCoreChatConfiguration(
            modelID: "codex/gpt-test",
            reasoningEffort: .high,
            permissionMode: .justRead,
            confirmBigActions: false
        )
        let service = AgentCoreService(dataRoot: root) { _, _, _ in .null }
        let conversation = service.conversation(defaultConfiguration: initial)
        XCTAssertEqual(conversation.configuration, initial)

        let changed = AgentCoreChatConfiguration(
            modelID: "claude-code/sonnet-test",
            reasoningEffort: .low,
            permissionMode: .workAnywhere,
            confirmBigActions: true
        )
        await conversation.updateConfiguration(changed)
        await conversation.clear()

        let reloaded = AgentCoreService(dataRoot: root) { _, _, _ in .null }
            .conversation(defaultConfiguration: initial)
        XCTAssertEqual(reloaded.configuration, changed)
    }

    func testLegacySnapshotModelSeedsMissingChatConfiguration() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let initial = AgentCoreChatConfiguration(
            modelID: "default/model",
            reasoningEffort: .medium,
            permissionMode: .workWithCare,
            confirmBigActions: true
        )
        let conversation = AgentCoreService(dataRoot: root) { _, _, _ in .null }
            .conversation(defaultConfiguration: initial)
        conversation.handle(.object(["type": .string("text"), "delta": .string("persist")]))
        let display = conversation.workspaceURL
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("display.json")
        var snapshot = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: display)) as? [String: Any])
        snapshot["modelID"] = "legacy/model"
        snapshot.removeValue(forKey: "configuration")
        try JSONSerialization.data(withJSONObject: snapshot).write(to: display)

        let migrated = AgentCoreService(dataRoot: root) { _, _, _ in .null }
            .conversation(defaultConfiguration: initial)
        XCTAssertEqual(migrated.configuration.modelID, "legacy/model")
        XCTAssertEqual(migrated.configuration.reasoningEffort, .medium)
        XCTAssertEqual(migrated.configuration.permissionMode, .workWithCare)
        XCTAssertTrue(migrated.configuration.confirmBigActions)
    }

    func testHomeCommandRegistryHandlesKnownAndUnknownCommandsLocally() {
        XCTAssertEqual(AgentCoreCommandRegistry.resolve("/clear"), .clear)
        XCTAssertEqual(AgentCoreCommandRegistry.resolve("/compact"), .compact)
        XCTAssertEqual(AgentCoreCommandRegistry.resolve("/model"), .openModel)
        XCTAssertEqual(AgentCoreCommandRegistry.resolve("/thinking"), .openThinking)
        XCTAssertEqual(AgentCoreCommandRegistry.resolve("/permissions"), .openPermissions)
        XCTAssertEqual(AgentCoreCommandRegistry.resolve("/usage"), .openUsage)
        XCTAssertEqual(AgentCoreCommandRegistry.resolve("/wat"), .unknown("/wat"))
        XCTAssertNil(AgentCoreCommandRegistry.resolve("explain /clear"))
        XCTAssertEqual(AgentCoreCommandRegistry.suggestions.map(\.trigger), [
            "/clear", "/compact", "/model", "/thinking", "/permissions", "/usage"
        ])
    }

    func testDurableStreamProjectionPreservesDraftAndStructuredEvents() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = AgentCoreService(dataRoot: root) { _, _, _ in .null }
        let conversation = service.conversation()
        conversation.handle(.object(["type": .string("text"), "delta": .string("Hello ")]))
        conversation.handle(.object(["type": .string("text"), "delta": .string("world")]))
        let result = GizmoValueV2.object(["rows": .array([.object(["number": .number(4), "enabled": .bool(true)])])])
        conversation.handle(.object(["type": .string("tool"), "id": .string("call"), "name": .string("gizmos_list"), "status": .string("completed"), "result": result]))
        let draft = GizmoValueV2.object(["draftID": .string("immutable-draft"), "fingerprint": .string("exact"), "manifest": .object(["name": .string("Example")])])
        conversation.handle(.object(["type": .string("draft"), "value": draft]))
        conversation.handle(.object(["type": .string("text"), "delta": .string("After tool")]))
        conversation.handle(.object(["type": .string("tool"), "id": .string("call"), "name": .string("gizmos_list"), "status": .string("completed"), "result": result]))
        conversation.handle(.object(["type": .string("draft"), "value": draft]))
        XCTAssertEqual(conversation.timeline.map(\.kind), [.message, .tool, .draft, .message])
        let reloaded = AgentCoreService(dataRoot: root) { _, _, _ in .null }.conversation()
        XCTAssertEqual(reloaded.messages.map(\.text), ["Hello world", "After tool"])
        XCTAssertEqual(reloaded.timeline, conversation.timeline)
        XCTAssertEqual(reloaded.events.first?.result, result)
        XCTAssertEqual(reloaded.drafts.first?.value, draft)
        XCTAssertTrue(service.conversation() === conversation)
        XCTAssertTrue(service.conversation(id: "custom").messages.isEmpty)
    }

    func testQuestionCanAppearAfterToolAndBeAnsweredOrCancelled() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let conversation = AgentCoreService(dataRoot: root) { _, _, _ in .null }.conversation(id: "custom-agent")
        conversation.handle(.object(["type": .string("tool"), "id": .string("prior"), "name": .string("gizmos_run"), "status": .string("completed")]))
        conversation.handle(.object(["type": .string("host_request"), "requestID": .string("q1"), "method": .string("ask_user"), "params": .object(["questions": .array([.object(["question": .string("Which sources?"), "options": .array([.string("Local notes"), .string("Web")])])])])]))
        await Task.yield()
        XCTAssertEqual(conversation.pendingQuestion?.questions, ["Which sources?"])
        XCTAssertEqual(conversation.pendingQuestion?.items.first?.options, ["Local notes", "Web"])
        await conversation.answer(["Local notes"])
        XCTAssertNil(conversation.pendingQuestion)
        XCTAssertEqual(conversation.messages.last?.text, "Local notes")
        conversation.handle(.object(["type": .string("host_request"), "requestID": .string("q2"), "method": .string("ask_user"), "params": .object(["questions": .array([.object(["question": .string("Continue?"), "options": .array([.string("Continue"), .string("Stop")])])])])]))
        await Task.yield()
        conversation.cancel()
        XCTAssertNil(conversation.pendingQuestion)
        await Task.yield()
    }

    func testQuestionPayloadRequiresTwoToFourNonemptyOptionsPerItem() throws {
        let valid = GizmoValueV2.object(["questions": .array([
            .object(["question": .string("Where should this go?"), "options": .array([.string("Notes"), .string("Mail")])]),
            .object(["question": .string("How should it sound?"), "options": .array([.string("Brief"), .string("Warm"), .string("Formal"), .string("Playful")])])
        ])])
        XCTAssertEqual(
            try AgentCoreConversation.questionItems(from: valid),
            [
                .init(question: "Where should this go?", options: ["Notes", "Mail"]),
                .init(question: "How should it sound?", options: ["Brief", "Warm", "Formal", "Playful"])
            ]
        )

        let malformed: [GizmoValueV2] = [
            .object(["questions": .array([.string("Legacy question")])]),
            .object(["questions": .array([.object(["question": .string("Where?"), "options": .array([.string("Notes")])])])]),
            .object(["questions": .array([.object(["question": .string("Where?"), "options": .array([.string("A"), .string("B"), .string("C"), .string("D"), .string("E")])])])]),
            .object(["questions": .array([.object(["question": .string("Where?"), "options": .array([.string("Notes"), .string("  ")])])])])
        ]
        for payload in malformed {
            XCTAssertThrowsError(try AgentCoreConversation.questionItems(from: payload))
        }
    }

    func testQuestionPayloadMatchesTaskOneRequestAndTextLimits() throws {
        let maximumQuestion = GizmoValueV2.object([
            "question": .string(String(repeating: "q", count: 1_024)),
            "options": .array([.string(String(repeating: "o", count: 200)), .string("Other")])
        ])
        XCTAssertEqual(try AgentCoreConversation.questionItems(from: .object([
            "questions": .array(Array(repeating: maximumQuestion, count: 6))
        ])).count, 6)
        let maximumMultibyteQuestion = GizmoValueV2.object([
            "question": .string(String(repeating: "🙂", count: 256)),
            "options": .array([.string(String(repeating: "🙂", count: 50)), .string("Other")])
        ])
        XCTAssertEqual(try AgentCoreConversation.questionItems(from: .object([
            "questions": .array([maximumMultibyteQuestion])
        ])).count, 1)

        let malformed: [GizmoValueV2] = [
            .object(["questions": .array(Array(repeating: maximumQuestion, count: 7))]),
            .object(["questions": .array([.object([
                "question": .string(String(repeating: "q", count: 1_025)),
                "options": .array([.string("One"), .string("Two")])
            ])])]),
            .object(["questions": .array([.object([
                "question": .string(" " + String(repeating: "q", count: 1_024)),
                "options": .array([.string("One"), .string("Two")])
            ])])]),
            .object(["questions": .array([.object([
                "question": .string("Which?"),
                "options": .array([.string(String(repeating: "o", count: 201)), .string("Two")])
            ])])]),
            .object(["questions": .array([.object([
                "question": .string("Which?"),
                "options": .array([.string(" " + String(repeating: "o", count: 200)), .string("Two")])
            ])])]),
            .object(["questions": .array([.object([
                "question": .string(String(repeating: "🙂", count: 257)),
                "options": .array([.string("One"), .string("Two")])
            ])])]),
            .object(["questions": .array([.object([
                "question": .string("Which?"),
                "options": .array([.string(String(repeating: "🙂", count: 51)), .string("Two")])
            ])])])
        ]
        for payload in malformed {
            XCTAssertThrowsError(try AgentCoreConversation.questionItems(from: payload))
        }
    }

    func testSidecarDiagnosticRedactsAuthBridgeCredentialNames() {
        let diagnostic = AgentCoreConversation.sanitizedDiagnostic(Data("accessTokenOrKey=do-not-show-this".utf8))
        XCTAssertEqual(diagnostic, "accessTokenOrKey=[REDACTED]")
    }

    func testSidecarDiagnosticRedactsQuotedJSONCredentialValuesBeforeBounding() {
        let diagnostics = [
            #"{"api_key":"secret-api-key","accessTokenOrKey":"secret-access-key","message":"Request failed"}"#,
            #"{"password":"secret-prefix\"secret-suffix","token":"secret-token"}"#,
            "{\"api_key\":\"secret-prefix-" + String(repeating: "x", count: 8_192) + "-secret-suffix\"}"
        ]
        for raw in diagnostics {
            let diagnostic = AgentCoreConversation.sanitizedDiagnostic(Data(raw.utf8))
            XCTAssertTrue(diagnostic.contains("[REDACTED]"), diagnostic)
            XCTAssertFalse(diagnostic.contains("secret"), diagnostic)
            XCTAssertFalse(diagnostic.contains(String(repeating: "x", count: 100)), diagnostic)
            XCTAssertLessThanOrEqual(diagnostic.utf8.count, 4_096)
        }
        XCTAssertTrue(AgentCoreConversation.sanitizedDiagnostic(Data(diagnostics[0].utf8)).contains("Request failed"))
    }

    func testPartialQuestionAnswersSurviveReacquiringConversationAndSubmitOnlyWhenComplete() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = AgentCoreService(dataRoot: root) { _, _, _ in .null }
        let home = service.conversation()
        home.handle(.object(["type": .string("host_request"), "requestID": .string("multi"), "method": .string("ask_user"), "params": .object(["questions": .array([
            .object(["question": .string("Which source?"), "options": .array([.string("Local notes"), .string("Web")])]),
            .object(["question": .string("Which format?"), "options": .array([.string("Brief"), .string("Detailed")])])
        ])])]))
        await Task.yield()
        await home.answer(["Local notes"])
        XCTAssertEqual(home.pendingQuestion?.id, "multi")
        XCTAssertEqual(home.pendingQuestion?.current?.question, "Which format?")
        XCTAssertEqual(home.pendingQuestion?.answers, ["Local notes"])
        XCTAssertTrue(home.messages.isEmpty, "A partial answer must not be submitted to the agent")

        _ = service.conversation(id: "ring")
        let returnedHome = service.conversation()
        XCTAssertTrue(returnedHome === home)
        XCTAssertEqual(returnedHome.pendingQuestion?.current?.question, "Which format?")
        await returnedHome.answer(["Brief"])

        XCTAssertNil(returnedHome.pendingQuestion)
        XCTAssertEqual(returnedHome.messages.map(\.text), ["Local notes\nBrief"])
        returnedHome.cancel()
        await Task.yield()
    }

    func testStaleQuestionChoiceCannotAnswerAnotherItemOrReplacementQuestion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let conversation = AgentCoreService(dataRoot: root) { _, _, _ in .null }.conversation()
        let params = GizmoValueV2.object(["questions": .array([
            .object(["question": .string("First?"), "options": .array([.string("A"), .string("B")])]),
            .object(["question": .string("Second?"), "options": .array([.string("A"), .string("B")])])
        ])])
        func ask(_ id: String) async {
            conversation.handle(.object(["type": .string("host_request"), "requestID": .string(id), "method": .string("ask_user"), "params": params]))
            await Task.yield()
        }
        await ask("first")
        await conversation.selectAnswer("A", questionID: "first", index: 0)
        await conversation.selectAnswer("A", questionID: "first", index: 0)
        XCTAssertEqual(conversation.pendingQuestion?.answers, ["A"])
        XCTAssertTrue(conversation.messages.isEmpty)
        await ask("replacement")
        await conversation.selectAnswer("B", questionID: "first", index: 1)
        XCTAssertEqual(conversation.pendingQuestion?.answers, [])
        XCTAssertEqual(conversation.pendingQuestion?.current?.question, "First?")
        await conversation.selectAnswer("Not offered", questionID: "replacement", index: 0)
        XCTAssertEqual(conversation.pendingQuestion?.answers, [])
        await conversation.selectAnswer(AgentCoreQuestion.decideAnswer, questionID: "replacement", index: 0)
        XCTAssertEqual(conversation.pendingQuestion?.answers, [AgentCoreQuestion.decideAnswer])
        conversation.cancel()
        XCTAssertNil(conversation.pendingQuestion)
        await Task.yield()
    }

    func testSidecarDiagnosticRedactsCredentialBeforeApplyingItsByteLimit() {
        let credential = "credential-start-" + String(repeating: "x", count: 8_192)
        let diagnostic = AgentCoreConversation.sanitizedDiagnostic(Data("api_key=\(credential)".utf8))
        XCTAssertEqual(diagnostic, "api_key=[REDACTED]")
        XCTAssertLessThanOrEqual(diagnostic.utf8.count, 4_096)
    }

    func testClearChangesSessionWithoutErasingOtherConversation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = AgentCoreService(dataRoot: root) { _, _, _ in .null }
        let home = service.conversation(), custom = service.conversation(id: "custom")
        home.handle(.object(["type": .string("text"), "delta": .string("Home")]))
        custom.handle(.object(["type": .string("text"), "delta": .string("Custom")]))
        await home.clear()
        let reloaded = AgentCoreService(dataRoot: root) { _, _, _ in .null }
        XCTAssertTrue(reloaded.conversation().messages.isEmpty)
        XCTAssertEqual(reloaded.conversation(id: "custom").messages.first?.text, "Custom")
    }
    func testLegacySnapshotReconstructsTimelineAndClearChangesOnlyCurrentWorkspace() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = AgentCoreService(dataRoot: root) { _, _, _ in .null }
        let conversation = service.conversation()
        conversation.handle(.object(["type": .string("text"), "delta": .string("Legacy message")]))
        conversation.handle(.object(["type": .string("tool"), "id": .string("legacy-call"), "name": .string("gizmos_list"), "status": .string("completed")]))
        let display = conversation.workspaceURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("display.json")
        var snapshot = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: display)) as? [String: Any])
        snapshot.removeValue(forKey: "timeline")
        try JSONSerialization.data(withJSONObject: snapshot).write(to: display)
        let reopened = AgentCoreService(dataRoot: root) { _, _, _ in .null }.conversation()
        XCTAssertEqual(reopened.timeline.map(\.kind), [.message, .tool])
        XCTAssertEqual(reopened.workspaceURL, conversation.workspaceURL)
        let oldWorkspace = reopened.workspaceURL
        let otherWorkspace = service.conversation(id: "other").workspaceURL
        await reopened.clear()
        XCTAssertNotEqual(reopened.workspaceURL, oldWorkspace)
        XCTAssertTrue(reopened.timeline.isEmpty)
        XCTAssertEqual(service.conversation(id: "other").workspaceURL, otherWorkspace)
    }

    func testRestoredRunningToolsBecomePersistedInterruptedFailuresWithoutChangingTimeline() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let conversation = AgentCoreService(dataRoot: root) { _, _, _ in .null }.conversation()
        let partial = GizmoValueV2.object(["details": .object(["runID": .string("retained-run")])])
        conversation.handle(.object(["type": .string("tool"), "id": .string("in-flight"), "name": .string("gizmos_run"), "status": .string("running"), "result": partial]))
        conversation.handle(.object(["type": .string("tool"), "id": .string("done"), "name": .string("gizmos_list"), "status": .string("completed"), "result": .array([])]))
        conversation.handle(.object(["type": .string("tool"), "id": .string("already-failed"), "name": .string("gizmos_run"), "status": .string("failed"), "result": .string("Earlier failure")]))
        let originalTimeline = conversation.timeline
        let reopened = AgentCoreService(dataRoot: root) { _, _, _ in .null }.conversation()
        XCTAssertFalse(reopened.isRunning)
        XCTAssertNil(reopened.pendingQuestion)
        XCTAssertEqual(reopened.timeline, originalTimeline)
        XCTAssertEqual(reopened.events.map(\.status), ["failed", "completed", "failed"])
        XCTAssertEqual(reopened.events[0].result?["details"], partial["details"])
        let interruption = try XCTUnwrap(reopened.events[0].result?["content"]?.arrayValue?.last?["text"]?.stringValue)
        XCTAssertTrue(interruption.contains("Interrupted"))
        XCTAssertTrue(interruption.contains("outcome is unknown"))
        XCTAssertEqual(reopened.events[1], conversation.events[1])
        XCTAssertEqual(reopened.events[2], conversation.events[2])
        let display = reopened.workspaceURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("display.json")
        let persisted = try Data(contentsOf: display)
        let saved = try JSONDecoder().decode(GizmoValueV2.self, from: persisted)
        XCTAssertEqual(saved["events"]?.arrayValue?.first?["status"], .string("failed"))
        let again = AgentCoreService(dataRoot: root) { _, _, _ in .null }.conversation()
        XCTAssertEqual(again.events, reopened.events)
        XCTAssertEqual(try Data(contentsOf: display), persisted)
    }

}
