@testable import Gizmate
import IOKit.pwr_mgt
import XCTest

/// A save reloads a resident into the same instance: what the old page held must end with it.
@MainActor
final class WebGizmoReloadTests: XCTestCase {
    func testAReloadReleasesTheOldPagesKeepAwake() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "reload-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"name": "Awake", "icon": "cup.and.saucer", "place": "left"}"#.utf8).write(to: folder.appending(path: "gizmo.json"))
        try Data("<p>awake</p>".utf8).write(to: folder.appending(path: "index.html"))
        let instance = WebGizmoInstance(gizmo: try WebGizmo.load(id: "awake", folder: folder), mode: .live, storage: [:])

        var id = IOPMAssertionID(0)
        XCTAssertEqual(IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                   IOPMAssertionLevel(kIOPMAssertionLevelOn), "Gizmate reload test" as CFString, &id), kIOReturnSuccess)
        instance.assertions.insert(id)
        instance.load()

        XCTAssertTrue(instance.assertions.isEmpty)
        XCTAssertNil(IOPMAssertionCopyProperties(id)?.takeRetainedValue(), "the old page's assertion is still held")
    }
}
