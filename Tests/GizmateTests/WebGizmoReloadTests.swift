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
        let recording = NSObject()
        instance.recorder = recording
        instance.load()

        XCTAssertTrue(instance.assertions.isEmpty)
        XCTAssertNil(IOPMAssertionCopyProperties(id)?.takeRetainedValue(), "the old page's assertion is still held")
        XCTAssertTrue(instance.recorder === recording, "a save must not end a running recording")
    }

    /// A preview whose page is gone by the time it loads ends at once: nothing else would end it.
    func testAPreviewWithNoPageLeftEnds() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "gone-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"name": "Gone", "icon": "doc", "place": "ring"}"#.utf8).write(to: folder.appending(path: "gizmo.json"))
        try Data("<p>gone</p>".utf8).write(to: folder.appending(path: "index.html"))
        let preview = WebGizmoInstance(gizmo: try WebGizmo.load(id: "gone", folder: folder), mode: .preview, storage: [:])
        var ended = false
        preview.onClose = { ended = true }
        try FileManager.default.removeItem(at: folder.appending(path: "index.html"))
        preview.load()
        XCTAssertTrue(ended)
    }

    /// Launch trusts a preview.png only when a preview drew it after the last change to the gizmo.
    func testOnlyAPreviewsOwnPictureStandsInAtLaunch() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "previewed-\(UUID().uuidString)")
        let state = folder.appending(path: ".gizmate")
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        try Data(#"{"name": "Ring", "icon": "doc", "place": "ring"}"#.utf8).write(to: folder.appending(path: "gizmo.json"))
        try Data("<p>ring</p>".utf8).write(to: folder.appending(path: "index.html"))
        let gizmo = try WebGizmo.load(id: "ring", folder: folder)
        let past = Date().addingTimeInterval(-60)
        for file in ["gizmo.json", "index.html"] {
            try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: folder.appending(path: file).path)
        }

        try Data("png".utf8).write(to: state.appending(path: "preview.png"))
        XCTAssertFalse(WebGizmos.previewIsCurrent(gizmo), "a picture a real run wrote is not a preview")
        try Data().write(to: state.appending(path: "preview-rendered"))
        XCTAssertTrue(WebGizmos.previewIsCurrent(gizmo))
        try Data("<p>changed</p>".utf8).write(to: folder.appending(path: "index.html"))
        XCTAssertFalse(WebGizmos.previewIsCurrent(gizmo), "an edit since the preview needs a new one")
    }
}
