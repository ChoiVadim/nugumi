import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class HomeChatPaneTests: XCTestCase {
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
}
