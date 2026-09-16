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
        var text: String?
        var textNote: String?
        var folder: String?
        var selected: [String] = []
        func frontmostApplication() -> FrontWindowApplication? { app }
        func windowTitle(pid: pid_t) -> String? { title }
        func page(pid: pid_t, bundleID: String?) -> BrowserPage? {
            BrowserPageReader.isBrowser(bundleID) ? BrowserPage(url: url, text: text, textNote: textNote) : nil
        }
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
            "textNote": .string("Finder is not a browser, so there is no page text; text is read from the page a browser shows."),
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
        XCTAssertEqual(FrontWindowReader.shape, "{app, bundleID, title, url, text, textNote, path, selection}")
    }

    /// tester1 round 18, request 1: "summarise the page I am reading" had
    /// the address and the title and nothing to read.
    func testABrowserGivesItsPageAddressAndTextBesideTheTitle() throws {
        let stub = Stub(app: .init(name: "Safari", bundleID: "com.apple.Safari", pid: 42), title: "Small tools beat big platforms",
                        url: "https://example.com/post", text: "Small tools beat big platforms\nA tool you can hold in one hand…")
        XCTAssertEqual(try FrontWindowReader.value(from: stub), .object([
            "app": .string("Safari"), "bundleID": .string("com.apple.Safari"),
            "title": .string("Small tools beat big platforms"), "url": .string("https://example.com/post"),
            "text": .string("Small tools beat big platforms\nA tool you can hold in one hand…"),
        ]))
    }

    func testAPageCutOrWithoutTextSaysSoInTheNote() throws {
        var stub = Stub(app: .init(name: "Safari", bundleID: "com.apple.Safari", pid: 42), title: "Long read",
                        url: "https://example.com/long", text: "The first 200,000 characters", textNote: BrowserPageReader.cutNote(200_000))
        var record = try FrontWindowReader.value(from: stub).objectValue ?? [:]
        XCTAssertEqual(record["text"], .string("The first 200,000 characters"))
        XCTAssertEqual(record["textNote"], .string("text is the first 200,000 characters of the page; the rest was cut."))
        stub.text = nil
        stub.textNote = BrowserPageReader.PageError.noWebArea.description
        record = try FrontWindowReader.value(from: stub).objectValue ?? [:]
        XCTAssertNil(record["text"])
        XCTAssertEqual(record["url"], .string("https://example.com/long"))
        XCTAssertEqual(record["textNote"], .string("Couldn't find a readable web page in the browser window."))
    }

    func testAnotherAppGivesNoAddressNoTextAndAnEmptyTitleWhenItHasNone() throws {
        let stub = Stub(app: .init(name: "TextEdit", bundleID: "com.apple.TextEdit", pid: 7), title: nil, url: "https://not-a-browser.example", text: "not read")
        XCTAssertEqual(try FrontWindowReader.value(from: stub), .object([
            "app": .string("TextEdit"), "bundleID": .string("com.apple.TextEdit"), "title": .string(""),
            "textNote": .string("TextEdit is not a browser, so there is no page text; text is read from the page a browser shows."),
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
        XCTAssertTrue(guide.contains("frontWindow = the front application, read through Accessibility, as one record {app, bundleID, title, url, text, textNote, path, selection}"))
        XCTAssertTrue(guide.contains("url and text only when it is a browser (Safari, Chrome and the Chromium family, Arc, Aside, Zen, Firefox) showing a page, text being the page's readable text as the browser exposes it to Accessibility (what a person reading the page sees, a page behind a login included, up to 200,000 characters), textNote saying when the rest was cut or why there is no text (the app is no browser, or the page has none)"))
        XCTAssertTrue(guide.contains("in Finder path, the folder its front window shows, and selection, the selected items' paths (an array, empty when none)"))
        XCTAssertTrue(guide.contains("give a prompt that summarises or translates the page that record, since the text reaches it as part of the JSON"))
        XCTAssertTrue(GizmoComponentCatalog.permissions["input.frontWindow"]?.contains("the page address and the page's readable text") ?? false)
        XCTAssertTrue(GizmoComponentCatalog.permissions["input.frontWindow"]?.contains("in Finder, also the front window's folder and the selected items") ?? false)
        XCTAssertTrue(guide.contains("Never drive another application from the script with AppleScript or osascript"))
        // tester1 round 13 N3: the rule is enforced, and the guide says so.
        XCTAssertTrue(guide.contains("Staging refuses a script that runs AppleScript (osascript, NSAppleScript), drives an application through Scripting Bridge, loads a private framework, calls Accessibility (AXUIElement), posts keyboard or mouse events (CGEventPost, pyautogui, pynput) or opens a URL or file through the open command (by name or at /usr/bin/open, in a list or a shell string), webbrowser or NSWorkspace, and names the line and the capabilities_list entry that does the job, or says no entry does."))
        // Round 16 N8: locale is read over MCP; the front window still is not.
        XCTAssertTrue(guide.contains("a record for frontWindow (and one for locale or power only to run as another Mac would)"))
    }
}
