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
        var folder: String?
        var selected: [String] = []
        func frontmostApplication() -> FrontWindowApplication? { app }
        func windowTitle(pid: pid_t) -> String? { title }
        func pageURL(pid: pid_t, bundleID: String?) -> String? { BrowserPageReader.isBrowser(bundleID) ? url : nil }
        func finderFolder(pid: pid_t) -> String? { folder }
        func finderSelection(pid: pid_t) -> [String] { selected }
    }

    /// tester1 round 12, request 8: "the front Finder folder" had only the
    /// window's title, the folder's name, and the agent took the selected
    /// file's parent instead.
    func testFinderGivesItsFrontFolderAndSelectionAndOtherAppsDoNot() throws {
        let finder = Stub(app: .init(name: "Finder", bundleID: "com.apple.finder", pid: 9), title: "r12-repo",
                          folder: "/Users/me/r12-repo", selected: ["/Users/me/r12-repo/notes.txt", "/Users/me/r12-repo/docs"])
        XCTAssertEqual(try FrontWindowReader.value(from: finder), .object([
            "app": .string("Finder"), "bundleID": .string("com.apple.finder"), "title": .string("r12-repo"),
            "path": .string("/Users/me/r12-repo"),
            "selection": .array([.string("/Users/me/r12-repo/notes.txt"), .string("/Users/me/r12-repo/docs")]),
        ]))
        var recents = finder
        recents.folder = nil
        recents.selected = []
        XCTAssertEqual(try FrontWindowReader.value(from: recents)["selection"], .array([]), "nothing selected is an empty list")
        XCTAssertNil(try FrontWindowReader.value(from: recents)["path"], "a view that is no folder has no path")
        let editor = Stub(app: .init(name: "TextEdit", bundleID: "com.apple.TextEdit", pid: 7), title: "notes", folder: "/nowhere", selected: ["/x"])
        let record = try FrontWindowReader.value(from: editor)
        XCTAssertNil(record["path"])
        XCTAssertNil(record["selection"], "only Finder has a folder and a selection")
        XCTAssertEqual(FrontWindowReader.shape, "{app, bundleID, title, url, path, selection}")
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
        XCTAssertTrue(guide.contains("frontWindow = the front application, read through Accessibility, as one record {app, bundleID, title, url, path, selection}"))
        XCTAssertTrue(guide.contains("in Finder path, the folder its front window shows, and selection, the selected items' paths (an array, empty when none)"))
        XCTAssertTrue(GizmoComponentCatalog.permissions["input.frontWindow"]?.contains("in Finder, also the front window's folder and the selected items") ?? false)
        XCTAssertTrue(guide.contains("Never drive another application from the script with AppleScript or osascript"))
        // tester1 round 13 N3: the rule is enforced, and the guide says so.
        XCTAssertTrue(guide.contains("Staging refuses a script that runs AppleScript (osascript, NSAppleScript), drives an application through Scripting Bridge, loads a private framework, calls Accessibility (AXUIElement), posts keyboard or mouse events (CGEventPost, pyautogui, pynput) or opens a URL or file through the open command (by name or at /usr/bin/open, in a list or a shell string), webbrowser or NSWorkspace, and names the line and the capabilities_list entry that does the job, or says no entry does."))
        // Round 16 N8: locale is read over MCP; the front window still is not.
        XCTAssertTrue(guide.contains("a record for frontWindow (and one for locale only to run as another Mac would)"))
    }
}
