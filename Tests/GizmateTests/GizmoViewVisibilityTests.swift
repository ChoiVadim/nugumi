import Foundation
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// One view replacing another in the same panel: a list of chats `unless`
/// state.thread, the chat `when` it. Asked for on 2026-09-23 when a tap on
/// an Instagram chat could only open the browser.
final class GizmoViewVisibilityTests: XCTestCase {
    private let thread = GizmoViewBindingV2(source: .state, path: ["thread"])

    private func manifest(thread value: GizmoValueV2 = .null) -> GizmoManifestV2 {
        .init(id: "user.chats", revision: "1", name: "Chats", origin: .user, experience: .app,
              views: [
                  .init(id: "chats", component: "list", bindings: ["items": .init(source: .state, path: ["chats"])], unless: thread),
                  .init(id: "chat", component: "text", bindings: ["content": .init(source: .state, path: ["thread", "title"])], when: thread),
              ],
              state: .init(defaultValue: .object(["chats": .array([]), "thread": value])))
    }

    func testNothingAndSomething() {
        for nothing: GizmoValueV2? in [nil, .null, .bool(false), .string(""), .array([]), .object([:])] {
            XCTAssertFalse(GizmoViewV2.holds(nothing), "\(String(describing: nothing))")
        }
        for something: GizmoValueV2 in [.bool(true), .string("a"), .number(0), .array([.null]), .object(["a": .null])] {
            XCTAssertTrue(GizmoViewV2.holds(something), "\(something)")
        }
    }

    func testTheChatReplacesTheListAndBackBringsItBack() {
        let closed = manifest()
        let open = manifest(thread: .object(["title": .string("jin_tonic01")]))
        func shown(_ m: GizmoManifestV2) -> [String] {
            m.views.filter { view in view.isShown { GizmoValuePath.read(m.state!.defaultValue, path: $0.path) } }.map(\.id)
        }
        XCTAssertEqual(shown(closed), ["chats"])
        XCTAssertEqual(shown(open), ["chat"])
        let rendered = GizmoRenderCheck.render(open, state: nil)
        XCTAssertEqual(rendered["views"]?.arrayValue?.first?["hidden"], nil, "with no state the list is not hidden")
    }

    func testItBindsStateOrTheRowAndIsValidated() throws {
        XCTAssertNoThrow(try manifest().validate())
        var constant = manifest()
        constant.views[1].when = .init(source: .constant, value: .bool(true))
        XCTAssertThrowsError(try constant.validate()) { error in
            XCTAssertTrue(error.localizedDescription.contains("$.views.chat.when"), error.localizedDescription)
        }
        XCTAssertTrue(GizmoComponentCatalog.kitRule.contains("One view replaces another in the same panel through when and unless"))
        XCTAssertTrue(GizmoWireSchemaV2.json.contains("\"when\""))
    }
}
