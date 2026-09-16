import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class HomeChatPaneTests: XCTestCase {
    func testSlashCompletionOnlyAppearsAtMessageStartAndFiltersCommands() {
        XCTAssertEqual(HomeChatCommandCompletion.matches("/").map(\.trigger), AgentCoreCommandRegistry.suggestions.map(\.trigger))
        XCTAssertEqual(HomeChatCommandCompletion.matches("/th").map(\.trigger), ["/thinking"])
        XCTAssertTrue(HomeChatCommandCompletion.matches("explain /th").isEmpty)
    }

    func testImageValidationUsesConversationModelInsteadOfToolDefaults() {
        XCTAssertNil(HomeChatModelPolicy.imageProblem(hasImages: true, model: .init(
            id: "vision", shortName: "Vision", displayName: "Vision", backend: .ollama(requiresAccount: false), supportsImages: true
        )))
        XCTAssertEqual(HomeChatModelPolicy.imageProblem(hasImages: true, model: .init(
            id: "text", shortName: "Text", displayName: "Text", backend: .ollama(requiresAccount: false), supportsImages: false
        )), "Choose a model that can see images for this conversation.")
        XCTAssertNil(HomeChatModelPolicy.imageProblem(hasImages: false, model: .init(
            id: "text", shortName: "Text", displayName: "Text", backend: .ollama(requiresAccount: false), supportsImages: false
        )))
    }

    func testVisibleProjectionKeepsMessagesDraftsArtifactsFailuresAndConversationErrors() {
        let timeline: [AgentCoreTimelineItem] = [
            .init(kind: .message, referenceID: "message"),
            .init(kind: .tool, referenceID: "routine"),
            .init(kind: .tool, referenceID: "artifact"),
            .init(kind: .tool, referenceID: "failed"),
            .init(kind: .draft, referenceID: "draft"),
        ]
        let events = [
            AgentCoreToolEvent(id: "routine", name: "gizmos_list", status: "completed", result: .object([:])),
            AgentCoreToolEvent(id: "artifact", name: "gizmos_run", status: "completed", result: .object([
                "details": .object(["artifacts": .array([.object(["id": .string("result")])])])
            ])),
            AgentCoreToolEvent(id: "failed", name: "workspace_write", status: "failed", result: .string("write failed")),
        ]

        XCTAssertEqual(
            HomeChatVisibleProjection.items(timeline: timeline, events: events, error: "Conversation stopped"),
            [
                .message("message"),
                .toolArtifacts("artifact"),
                .toolError("failed"),
                .draft("draft"),
                .conversationError("Conversation stopped"),
            ]
        )
    }

    func testActivityProjectionKeepsOnlyToolsFromLatestUserTurn() {
        let messages = [
            AgentCoreMessage(id: "old-user", role: "user", text: "old"),
            AgentCoreMessage(id: "old-answer", role: "assistant", text: "done"),
            AgentCoreMessage(id: "new-user", role: "user", text: "new"),
        ]
        let timeline: [AgentCoreTimelineItem] = [
            .init(kind: .message, referenceID: "old-user"),
            .init(kind: .tool, referenceID: "old-tool"),
            .init(kind: .message, referenceID: "old-answer"),
            .init(kind: .message, referenceID: "new-user"),
            .init(kind: .tool, referenceID: "new-tool"),
        ]
        let events = [
            AgentCoreToolEvent(id: "old-tool", name: "capabilities_list", status: "completed"),
            AgentCoreToolEvent(id: "new-tool", name: "gizmos_stage", status: "running"),
        ]

        XCTAssertEqual(
            HomeAgentActivityProjection.latestTurnEvents(
                timeline: timeline,
                messages: messages,
                events: events
            ),
            [events[1]]
        )
    }

    func testActivityProjectionUsesReadableToolLabels() {
        XCTAssertEqual(HomeAgentActivityProjection.label(for: "capabilities_list"), "Checking capabilities")
        XCTAssertEqual(HomeAgentActivityProjection.label(for: "gizmos_stage"), "Building tool preview")
        XCTAssertEqual(HomeAgentActivityProjection.label(for: "workspace_write"), "Writing workspace file")
        XCTAssertEqual(HomeAgentActivityProjection.label(for: "custom_operation"), "Custom operation")
    }

    func testSendDiscBecomesEnabledStopWhileRunningEvenWithEmptyDraft() {
        let running = ChatSendDiscPresentation(idle: true, isRunning: true)
        XCTAssertEqual(running.symbol, "stop.fill")
        XCTAssertEqual(running.label, "Stop")
        XCTAssertTrue(running.enabled)

        let empty = ChatSendDiscPresentation(idle: true, isRunning: false)
        XCTAssertEqual(empty.symbol, "arrow.up")
        XCTAssertEqual(empty.label, "Send")
        XCTAssertFalse(empty.enabled)
    }
}
