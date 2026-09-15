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
        let reloaded = AgentCoreService(dataRoot: root) { _, _, _ in .null }.conversation()
        XCTAssertEqual(reloaded.messages.map(\.text), ["Hello world"])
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
}
