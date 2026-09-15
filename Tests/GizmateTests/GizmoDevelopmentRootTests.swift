import Foundation
import XCTest
@testable import Gizmate

final class GizmoDevelopmentRootTests: XCTestCase {
    func testExplicitEnvironmentWinsOverPreviewBundleDirectory() {
        XCTAssertEqual(GizmatePaths.developmentSetting(
            environmentKey: "GIZMATE_DATA_ROOT", infoKey: "GizmateDevelopmentDataRoot",
            environment: ["GIZMATE_DATA_ROOT": "/tmp/explicit"],
            infoDictionary: ["GizmateDevelopmentDataRoot": "/tmp/preview"]), "/tmp/explicit")
    }

    func testDebugPreviewRetainsDataAndCredentialDirectoriesWithoutEnvironment() {
        let info: [String: Any] = ["GizmateDevelopmentDataRoot": "/tmp/preview",
                                   "GizmateDevelopmentCredentialRoot": "/tmp/credentials"]
        let data = GizmatePaths.developmentSetting(environmentKey: "GIZMATE_DATA_ROOT",
            infoKey: "GizmateDevelopmentDataRoot", environment: [:], infoDictionary: info)
        let credentials = GizmatePaths.developmentSetting(environmentKey: "GIZMATE_CREDENTIAL_ROOT",
            infoKey: "GizmateDevelopmentCredentialRoot", environment: [:], infoDictionary: info)
        #if DEBUG
        XCTAssertEqual(data, "/tmp/preview")
        XCTAssertEqual(credentials, "/tmp/credentials")
        #else
        XCTAssertNil(data)
        XCTAssertNil(credentials)
        #endif
    }

    func testEmptyExplicitDirectoryStillFailsClosedInsteadOfUsingBundleFallback() {
        let value = GizmatePaths.developmentSetting(environmentKey: "GIZMATE_DATA_ROOT",
            infoKey: "GizmateDevelopmentDataRoot", environment: ["GIZMATE_DATA_ROOT": ""],
            infoDictionary: ["GizmateDevelopmentDataRoot": "/tmp/preview"])
        XCTAssertEqual(value, "")
        XCTAssertThrowsError(try GizmatePaths.developmentRoot(value!))
    }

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
