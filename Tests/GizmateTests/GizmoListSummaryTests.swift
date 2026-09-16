import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 5 N5: the summary showed a translate-and-copy gizmo's output
/// as plain text and a clipboard list as nothing that runs by itself. What a
/// gizmo does with its values, and when it runs unasked, is summary material.
@MainActor
final class GizmoListSummaryTests: XCTestCase {
    func testTheSummaryCarriesDeliveryRetainAndLifecycle() {
        let copier = GizmoManifestV2(id: "stranger.copier", revision: "1", name: "Copier", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "source", type: .text, retain: true)],
                               outputs: [.init(name: "korean", type: .text, delivery: .clipboard)],
                               execution: .init(runtime: .prompt, instruction: "Translate"))])
        let entry = GizmoHostTools.listEntry(copier, reachable: true, enabled: true)
        let operation = entry["operations"]?.arrayValue?.first
        XCTAssertEqual(operation?["outputs"]?.arrayValue?.first?["delivery"], .string("clipboard"))
        XCTAssertEqual(operation?["inputs"]?.arrayValue?.first?["retain"], .bool(true))
        XCTAssertNil(entry["lifecycle"], "a tool without one says nothing")

        let history = GizmoManifestV2(id: "stranger.history", revision: "1", name: "History (keeps passwords too)", origin: .user, experience: .app,
            operations: [.init(id: "capture", execution: .init(runtime: .python, entry: "main.py"))],
            views: [.init(id: "list", component: "list")],
            lifecycle: .init(onClipboardChange: "capture"),
            state: .init(defaultValue: .object(["items": .array([])])))
        let app = GizmoHostTools.listEntry(history, reachable: true, enabled: true)
        XCTAssertEqual(app["lifecycle"], .object(["onClipboardChange": .string("capture")]))
        XCTAssertNil(app["operations"]?.arrayValue?.first?["inputs"]?.arrayValue?.first?["retain"])
    }
}
