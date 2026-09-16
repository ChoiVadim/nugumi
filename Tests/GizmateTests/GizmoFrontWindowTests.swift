import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 8, request 4 and N2: "a link to this page" needed the
/// front browser's address, and a script asking the browser raised an
/// Automation prompt no agent could answer. The front window is an
/// acquisition read through Accessibility, one record, and the guide says
/// not to drive other apps from a script.
@MainActor
final class GizmoFrontWindowTests: XCTestCase {
    private struct Stub: FrontWindowSource {
        var app: FrontWindowApplication?
        var title: String?
        var url: String?
        func frontmostApplication() -> FrontWindowApplication? { app }
        func windowTitle(pid: pid_t) -> String? { title }
        func pageURL(pid: pid_t, bundleID: String?) -> String? { BrowserPageReader.isBrowser(bundleID) ? url : nil }
    }

    func testABrowserGivesItsPageAddressBesideTheTitle() throws {
        let stub = Stub(app: .init(name: "Safari", bundleID: "com.apple.Safari", pid: 42), title: "Small tools beat big platforms", url: "https://example.com/post")
        XCTAssertEqual(try FrontWindowReader.value(from: stub), .object([
            "app": .string("Safari"), "bundleID": .string("com.apple.Safari"),
            "title": .string("Small tools beat big platforms"), "url": .string("https://example.com/post"),
        ]))
    }

    func testAnotherAppGivesNoAddressAndAnEmptyTitleWhenItHasNone() throws {
        let stub = Stub(app: .init(name: "TextEdit", bundleID: "com.apple.TextEdit", pid: 7), title: nil, url: "https://not-a-browser.example")
        XCTAssertEqual(try FrontWindowReader.value(from: stub), .object([
            "app": .string("TextEdit"), "bundleID": .string("com.apple.TextEdit"), "title": .string(""),
        ]))
    }

    func testNoFrontApplicationIsAMissingInput() {
        XCTAssertThrowsError(try FrontWindowReader.value(from: Stub(app: nil, title: nil, url: nil))) { error in
            XCTAssertEqual(error as? GizmoPlatformError, .missingInput("frontWindow"))
        }
    }

    func testTheBrowsersThisMacRunsAreKnown() {
        for id in ["com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "at.studio.AsideBrowser", "app.zen-browser.zen"] {
            XCTAssertTrue(BrowserPageReader.isBrowser(id), id)
        }
        XCTAssertFalse(BrowserPageReader.isBrowser("com.apple.TextEdit"))
    }

    func testAccessibilityOffIsTheReasonItIsUnavailable() {
        XCTAssertNil(FrontWindowReader.unavailableReason(accessibilityTrusted: true))
        XCTAssertEqual(FrontWindowReader.unavailableReason(accessibilityTrusted: false), FrontWindowReader.accessibilityOffReason)
        XCTAssertTrue(FrontWindowReader.accessibilityOffReason.contains("System Settings"))
    }

    func testTheCatalogListsItAndStagingWantsARecordPort() throws {
        XCTAssertTrue(GizmoComponentCatalog.acquisitions.contains("frontWindow"))
        XCTAssertNotNil(GizmoComponentCatalog.permissions["input.frontWindow"])
        func manifest(type: GizmoDataTypeV2, multiple: Bool = false) -> GizmoManifestV2 {
            .init(id: "user.quote-link", revision: "1", name: "Quote with link", origin: .user,
                  operations: [.init(id: "run", inputs: [.init(name: "text", type: .text, acquisition: ["selection"]),
                                                          .init(name: "page", type: type, multiple: multiple, acquisition: ["frontWindow"])],
                                     outputs: [.init(name: "quote", type: .markdown, delivery: .clipboard)],
                                     execution: .init(runtime: .python, entry: "main.py"))])
        }
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest(type: .record)))
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(type: .text))) { error in
            XCTAssertTrue(error.localizedDescription.contains("declare it as type record"), error.localizedDescription)
        }
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(type: .record, multiple: true)))
    }

    func testTheGuideSaysWhatItIsAndWhyNotToDriveOtherApps() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("frontWindow = the front application, read through Accessibility, as one record {app, bundleID, title, url}"))
        XCTAssertTrue(guide.contains("Never drive another application from the script with AppleScript or osascript"))
        XCTAssertTrue(guide.contains("a record for frontWindow"))
    }
}
