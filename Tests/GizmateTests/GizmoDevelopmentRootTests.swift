import Foundation
import XCTest
@testable import Gizmate

final class GizmoDevelopmentRootTests: XCTestCase {
    func testRelativeAndRootPathsCannotFallBackToUserData() {
        for path in ["", "./preview", "~/preview", "/", "/tmp/..", "/tmp/\0preview"] {
            XCTAssertThrowsError(try GizmatePaths.developmentRoot(path), path)
        }
    }

    func testAbsoluteRootNormalizesWithoutCreatingOrSeedingIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let normalized = try GizmatePaths.developmentRoot(root.path + "/unused/../data")
        XCTAssertEqual(normalized.path, root.appendingPathComponent("data").path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }
}
