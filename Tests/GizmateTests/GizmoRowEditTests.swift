import Foundation
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// A card edited where it is, as a note is: a Notion page's title typed into
/// its own card in the list (2026-09-23).
@MainActor
final class GizmoRowEditTests: XCTestCase {
    private let title = GizmoViewBindingV2(source: .item, path: ["title"])

    private func manifest(itemsFromState: Bool = true) -> GizmoManifestV2 {
        let editor = GizmoViewV2(id: "editor", component: "form",
                                 controls: [.init(id: "title", kind: .text, label: nil, binding: title)],
                                 config: ["autosave": .bool(true)])
        let items = itemsFromState ? GizmoViewBindingV2(source: .state, path: ["pages"])
                                   : GizmoViewBindingV2(source: .constant, value: .array([]))
        return .init(id: "user.pages", revision: "1", name: "Pages", origin: .user, experience: .app,
                     views: [.init(id: "pages", component: "list", bindings: ["items": items], children: [editor])],
                     state: .init(defaultValue: .object(["pages": .array([
                         .object(["id": .string("a"), "title": .string("First")]),
                         .object(["id": .string("b"), "title": .string("Second")]),
                     ])])))
    }

    func testARowIsEditedInPlaceByItsID() throws {
        let manifest = manifest()
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest))
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = GizmoSurfaceModel(platform: GizmoPlatform(root: directory), manifest: manifest, initialRun: nil)
        let editor = manifest.views[0].children[0]
        let row = GizmoValueV2.object(["id": .string("b"), "title": .string("Second")])
        let control = GizmoSurfaceModel.control(editor.controls[0], inRow: ["pages", "b"])
        XCTAssertEqual(control.binding, .init(source: .state, path: ["pages", "b", "title"]))

        model.edit(control, text: "Second, renamed", item: row, holdsUntilSubmit: true)
        XCTAssertTrue(model.holdsStateEdits(in: editor, item: row, rowPath: ["pages", "b"]))
        model.saveNow(editor, item: row, rowPath: ["pages", "b"])
        XCTAssertEqual(model.value(.init(source: .state, path: ["pages", "b", "title"])), .string("Second, renamed"))
        XCTAssertEqual(model.value(.init(source: .state, path: ["pages", "a", "title"])), .string("First"), "only that row")
    }

    func testARowBindingOutsideAStateListIsRefusedWithTheReason() {
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(itemsFromState: false))) { error in
            XCTAssertTrue(error.localizedDescription.contains("binds the row"), error.localizedDescription)
        }
    }
}
