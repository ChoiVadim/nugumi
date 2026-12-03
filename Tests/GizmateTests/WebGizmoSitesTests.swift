@testable import Gizmate
import XCTest

/// `sites` in gizmo.json: which pages a ring button shows on.
final class WebGizmoSitesTests: XCTestCase {
    private func gizmo(_ sites: [String]) throws -> WebGizmo {
        let folder = FileManager.default.temporaryDirectory.appending(path: "sites-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let json = try JSONSerialization.data(withJSONObject: ["name": "PR", "icon": "doc", "place": "ring", "sites": sites])
        try json.write(to: folder.appending(path: "gizmo.json"))
        try Data("<p>pr</p>".utf8).write(to: folder.appending(path: "index.html"))
        return try WebGizmo.load(id: "pr", folder: folder)
    }

    func testAHostMatchesItselfAndItsSubdomains() throws {
        let pr = try gizmo(["github.com"])
        XCTAssertTrue(pr.showsOn(URL(string: "https://github.com/a/b")))
        XCTAssertTrue(pr.showsOn(URL(string: "https://www.github.com/")))
        XCTAssertTrue(pr.showsOn(URL(string: "https://gist.github.com/x")))
        XCTAssertFalse(pr.showsOn(URL(string: "https://notgithub.com/")))
        XCTAssertFalse(pr.showsOn(nil))
    }

    func testAPathPatternMatchesOnlyThosePages() throws {
        let pr = try gizmo(["github.com/*/pull/*"])
        XCTAssertTrue(pr.showsOn(URL(string: "https://github.com/ChoiVadim/nugumi/pull/12?diff=split")))
        XCTAssertFalse(pr.showsOn(URL(string: "https://github.com/ChoiVadim/nugumi/issues/3")))
    }

    func testNoSitesIsEverywhere() throws {
        XCTAssertTrue(try gizmo([]).showsOn(nil))
    }
}
