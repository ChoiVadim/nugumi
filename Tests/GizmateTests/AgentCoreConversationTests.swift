import XCTest
import GizmateToolAgentCore
@testable import Gizmate

@MainActor
final class AgentCoreConversationTests: XCTestCase {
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
        conversation.handle(.object(["type": .string("host_request"), "requestID": .string("q1"), "method": .string("ask_user"), "params": .object(["questions": .array([.string("Which sources?")])])]))
        await Task.yield()
        XCTAssertEqual(conversation.pendingQuestion?.questions, ["Which sources?"])
        await conversation.answer(["Local notes"])
        XCTAssertNil(conversation.pendingQuestion)
        XCTAssertEqual(conversation.messages.last?.text, "Local notes")
        conversation.handle(.object(["type": .string("host_request"), "requestID": .string("q2"), "method": .string("ask_user"), "params": .object(["questions": .array([.string("Continue?")])])]))
        await Task.yield()
        conversation.cancel()
        XCTAssertNil(conversation.pendingQuestion)
        await Task.yield()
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
