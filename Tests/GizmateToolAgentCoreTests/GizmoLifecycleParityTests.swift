import XCTest
@testable import GizmateToolAgentCore

/// The schema's lifecycle keys are the list of triggers; validation walks
/// `GizmoLifecycleV2.triggers`, and a key added to the schema alone would
/// stage a trigger whose operation nobody checked.
final class GizmoLifecycleParityTests: XCTestCase {
    func testValidationWalksEveryTriggerTheSchemaKnows() throws {
        let schema = try GizmoWireSchemaV2.value()
        let properties = schema["$defs"]?["GizmoLifecycleV2"]?["properties"]?.objectValue ?? [:]
        let triggers = Set(properties.filter { $0.value["type"]?.stringValue == "string" }.map(\.key))
        let walked = Set(GizmoLifecycleV2().triggers.map(\.name))
        XCTAssertFalse(triggers.isEmpty)
        XCTAssertEqual(triggers, walked)
        XCTAssertNotEqual(triggers.union(["onStray"]), walked, "the fixture discriminates")
        // Each names its own operation, and an unknown one is refused.
        let manifest = GizmoManifestV2(id: "user.countdown", revision: "1", name: "Countdown", origin: .user, experience: .app,
                                       operations: [.init(id: "end", execution: .init(runtime: .python, entry: "main.py"))],
                                       views: [.init(id: "clock", component: "timer")])
        var timed = manifest
        timed.lifecycle = .init(onTimerEnd: "end")
        XCTAssertNoThrow(try timed.validate())
        XCTAssertEqual(timed.lifecycle?.triggers.first { $0.name == "onTimerEnd" }?.operationID, "end")
        timed.lifecycle = .init(onTimerEnd: "missing")
        XCTAssertThrowsError(try timed.validate()) { error in
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.message, "Unknown lifecycle operation missing")
        }
    }
}
