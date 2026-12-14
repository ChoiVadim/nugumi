@testable import Gizmate
import XCTest

/// A press waits for the selection read only for a gizmo whose code can use it.
final class WebGizmoSelectionReadTests: XCTestCase {
    private func gizmo(_ files: [String: String]) throws -> WebGizmo {
        let folder = FileManager.default.temporaryDirectory.appending(path: "selection-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "lib"), withIntermediateDirectories: true)
        try Data(#"{"name": "T", "icon": "doc", "place": "ring"}"#.utf8).write(to: folder.appending(path: "gizmo.json"))
        for (path, text) in files { try Data(text.utf8).write(to: folder.appending(path: path)) }
        return try WebGizmo.load(id: "t", folder: folder)
    }

    func testAPageThatNeverSaysSelectionDoesNotWaitForOne() throws {
        XCTAssertFalse(try gizmo(["index.html": "<script>gizmate.screenshot()</script>"]).readsSelection)
    }

    func testTheCallInAPageOrAScriptBesideIt() throws {
        XCTAssertTrue(try gizmo(["index.html": "<script>gizmate.selection()</script>"]).readsSelection)
        XCTAssertTrue(try gizmo(["index.html": "<script src=lib/a.js></script>", "lib/a.js": "on('press', ({selection}) => go(selection))"]).readsSelection)
    }
}
