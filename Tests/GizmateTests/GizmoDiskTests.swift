import Foundation
import XCTest
@testable import Gizmate

final class GizmoDiskTests: XCTestCase {
    func testPackagePathsCannotTraverseOrFollowEscapingSymlinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["/tmp/file", "../file", "a/../../file", "./file", "a//file", "a\\file"] {
            XCTAssertThrowsError(try GizmoDisk.packageFile(path, under: root), path)
        }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("escape"), withDestinationURL: root.deletingLastPathComponent())
        XCTAssertThrowsError(try GizmoDisk.packageFile("escape/file", under: root))
        XCTAssertEqual(try GizmoDisk.packageFile("scripts/main.py", under: root).lastPathComponent, "main.py")
    }

    func testSiblingWithSharedPrefixIsNotContained() {
        XCTAssertFalse(GizmoDisk.contained(URL(fileURLWithPath: "/tmp/run-other/file"), in: URL(fileURLWithPath: "/tmp/run")))
        XCTAssertTrue(GizmoDisk.contained(URL(fileURLWithPath: "/tmp/run/sub/file"), in: URL(fileURLWithPath: "/tmp/run")))
    }

    func testImportRequiresARegularFileAndAnExplicitSourceRoot() throws {
        let root = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("result.txt")
        try Data("hello".utf8).write(to: file)
        XCTAssertEqual(try GizmoDisk.regularFile(file, within: [root]).lastPathComponent, "result.txt")
        XCTAssertThrowsError(try GizmoDisk.regularFile(file, within: []))
        XCTAssertThrowsError(try GizmoDisk.regularFile(root, within: [root]))
        XCTAssertThrowsError(try GizmoDisk.regularFile(file, within: [root], maximumBytes: 4))
    }
}
