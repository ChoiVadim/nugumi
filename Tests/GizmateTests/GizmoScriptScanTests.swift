import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 13 N3: the guide says a script never drives another app
/// with AppleScript, reaches a private framework or makes Accessibility
/// calls, and staging accepted all four packages that did. The scripts here
/// are tester1's own, as staged.
@MainActor
final class GizmoScriptScanTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("script-scan-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory)
        host = GizmoHostTools(platform: platform, library: GizmoLibraryService(
            packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private let why = "A gizmo's script never works the Mac around the catalog, with AppleScript, Scripting Bridge, a private framework, Accessibility calls, posted key and mouse events, or the open command and NSWorkspace's open calls: macOS answers AppleScript and Accessibility with a permission prompt no agent can answer and that outlives the run, a posted event lands in whatever is in front, a private framework changes with any macOS update, and what open does is a native action that needs no python runtime and no consent for local code, so staging refuses it."

    private func stage(_ script: String, id: String = "user.script", files extra: [String: String] = [:]) async -> String {
        let manifest = GizmoManifestV2(id: id, revision: "1", name: "Script", origin: .user,
                                       operations: [.init(id: "run", outputs: [.init(name: "text", type: .text, required: false)],
                                                          execution: .init(runtime: .python, entry: "main.py"))])
        var files: [String: GizmoValueV2] = ["main.py": .string(script)]
        for (path, text) in extra { files[path] = .string(text) }
        do {
            _ = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object(files)]), sessionID: "mcp")
            return "staged"
        } catch { return MCPSession.errorText(error) }
    }

    func testOsascriptForANotificationNamesDeliveryNotification() async {
        let refused = await stage("""
        # /// script
        # requires-python = ">=3.11"
        # ///
        import json, os, subprocess
        subprocess.run(["osascript", "-e", 'display notification "Time to stand up." with title "Reminder"'], check=True)
        json.dump({"outputs": {}}, open(os.environ["GIZMO_RESULT_FILE"], "w"))
        """)
        XCTAssertEqual(refused, "main.py line 5 runs AppleScript: subprocess.run([\"osascript\", \"-e\", 'display notification \"Time to stand up.\" with title \"Reminder\"'], check=True). \(why) What it does here is in capabilities_list: a notification is delivery notification on a text output. Build it with that instead and call gizmos_stage again.")
        XCTAssertTrue(platform.packages.drafts.isEmpty, "nothing staged")
    }

    func testSkyLightForDarkModeNamesSystemAppearance() async {
        let refused = await stage("""
        # /// script
        # requires-python = ">=3.9"
        # ///
        # Uses SkyLight, the framework System Settings itself calls, so no AppleScript
        # and no Automation prompt are involved.
        import ctypes, json, os

        payload = json.load(open(os.environ["GIZMO_INPUT_FILE"]))
        sl = ctypes.CDLL("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight")
        sl.SLSGetAppearanceThemeLegacy.restype = ctypes.c_bool
        sl.SLSSetAppearanceThemeLegacy(not sl.SLSGetAppearanceThemeLegacy())
        json.dump({"outputs": {}}, open(os.environ["GIZMO_RESULT_FILE"], "w"))
        """)
        XCTAssertEqual(refused, "main.py line 9 loads a private framework: sl = ctypes.CDLL(\"/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight\"). \(why) What it does here is in capabilities_list: switching light and dark is the native capability system.appearance. Build it with that instead and call gizmos_stage again.")
    }

    func testAccessibilityCallsThatMoveAWindowNameWindowPlace() async {
        let refused = await stage("""
        # /// script
        # dependencies = ["pyobjc-framework-ApplicationServices>=10"]
        # ///
        import ApplicationServices as AS
        ax_app = AS.AXUIElementCreateApplication(pid)
        def attr(element, name):
            err, value = AS.AXUIElementCopyAttributeValue(element, name, None)
            return value if err == 0 else None
        window = attr(ax_app, "AXFocusedWindow")
        AS.AXUIElementSetAttributeValue(window, "AXPosition", new_pos)
        AS.AXUIElementSetAttributeValue(window, "AXSize", new_size)
        """)
        XCTAssertEqual(refused, "main.py line 5 calls Accessibility (and 3 more lines): ax_app = AS.AXUIElementCreateApplication(pid). \(why) What it does here is in capabilities_list: moving or sizing the front window is the native capability window.place. Build it with that instead and call gizmos_stage again.",
                       "the focused-window read is part of placing it, so frontWindow is not offered")
    }

    func testFinderFrontFolderNamesFrontWindow() async {
        let refused = await stage("""
        import json, os, subprocess
        out = subprocess.run(["osascript", "-e", 'tell application "Finder" to get POSIX path of (target of front window as alias)'], capture_output=True, text=True)
        """)
        XCTAssertTrue(refused.hasPrefix("main.py line 2 runs AppleScript: out = subprocess.run("), refused)
        XCTAssertTrue(refused.hasSuffix("What it does here is in capabilities_list: what the front application shows (its name, window title, a browser's page address and text, Finder's folder and selection) is the acquisition frontWindow on a record input. Build it with that instead and call gizmos_stage again."), refused)
    }

    /// A need the catalog does not hold is said to be one, so the agent tells
    /// the person instead of building around it.
    func testSystemEventsKeystrokesAreAGapTheRefusalSays() async {
        let refused = await stage("""
        import subprocess
        script = '''
        tell application "System Events" to keystroke "t" using command down
        '''
        subprocess.run(["osascript", "-e", script])
        """, files: ["helper.py": "print('fine')"])
        XCTAssertEqual(refused, "main.py line 5 runs AppleScript: subprocess.run([\"osascript\", \"-e\", script]). \(why) What it does here is not in the catalog: typing keys or clicking in another application (delivery replace only puts a text output in place of the selected text). That cannot be built yet; tell the person so rather than building around it.")
    }

    /// tester1 round 14 R2: synthesized keystrokes typed a signature into
    /// whatever was in front, and staged. The catalog types nothing.
    func testPostedKeyEventsAreRefusedAsAGap() async {
        let refused = await stage("""
        # /// script
        # dependencies = ["pyobjc-framework-Quartz>=10"]
        # ///
        import json, os, time
        import Quartz

        def type_text(text):
            for char in text:
                for down in (True, False):
                    event = Quartz.CGEventCreateKeyboardEvent(None, 0, down)
                    Quartz.CGEventKeyboardSetUnicodeString(event, len(char), char)
                    Quartz.CGEventPost(Quartz.kCGHIDEventTap, event)

        type_text("Best regards, Jordan")
        json.dump({"outputs": {}}, open(os.environ["GIZMO_RESULT_FILE"], "w"))
        """)
        XCTAssertEqual(refused, "main.py line 10 posts keyboard or mouse events (and 1 more line): event = Quartz.CGEventCreateKeyboardEvent(None, 0, down). \(why) What it does here is not in the catalog: typing keys or clicking in another application (delivery replace only puts a text output in place of the selected text). That cannot be built yet; tell the person so rather than building around it.")

        let wrapped = await stage("import pyautogui\npyautogui.write('Best regards, Jordan')\n")
        XCTAssertTrue(wrapped.hasPrefix("main.py line 1 posts keyboard or mouse events (and 1 more line): import pyautogui. "), wrapped)
        let pynput = await stage("from pynput.keyboard import Controller\nController().type('hi')\n")
        XCTAssertTrue(pynput.hasPrefix("main.py line 1 posts keyboard or mouse events: from pynput.keyboard import Controller. "), pynput)
        XCTAssertTrue(platform.packages.drafts.isEmpty, "nothing staged")
    }

    /// tester1 round 15, request 8: "open the URL in my clipboard" ran
    /// `open` from python, and staged. The catalog opens.
    func testSubprocessOpenAndWebbrowserNameSystemOpen() async {
        let refused = await stage("""
        import json, os, re, subprocess
        payload = json.load(open(os.environ["GIZMO_INPUT_FILE"]))
        url = re.search(r"https?://\\S+", payload["inputs"]["clipboard"]).group(0)
        subprocess.run(["open", url], check=True)
        json.dump({"outputs": {"opened": "Opened " + url}}, open(os.environ["GIZMO_RESULT_FILE"], "w"))
        """)
        XCTAssertEqual(refused, "main.py line 4 opens a URL or file through the open command: subprocess.run([\"open\", url], check=True). \(why) What it does here is in capabilities_list: opening a URL or a file in its application, or in a named one, is the native capability system.open. Build it with that instead and call gizmos_stage again.")
        let shell = await stage("import os\nos.system(\"open -a Safari \" + url)\n")
        XCTAssertTrue(shell.hasPrefix("main.py line 2 opens a URL or file through the open command: os.system(\"open -a Safari \" + url). "), shell)
        let browser = await stage("import webbrowser\nwebbrowser.open(url)\n")
        XCTAssertTrue(browser.hasPrefix("main.py line 1 opens a URL or file through the open command (and 1 more line): import webbrowser. "), browser)
        XCTAssertTrue(platform.packages.drafts.isEmpty, "nothing staged")
    }

    /// tester1 round 16 N6: open at its full path, os.system with an
    /// f-string and pyobjc's NSWorkspace staged, and the first one's
    /// preview opened a page. Each is the same refusal naming system.open.
    func testUsrBinOpenOsSystemAndNSWorkspaceNameSystemOpen() async {
        let named = "What it does here is in capabilities_list: opening a URL or a file in its application, or in a named one, is the native capability system.open. Build it with that instead and call gizmos_stage again."
        let path = await stage("import subprocess\nsubprocess.run([\"/usr/bin/open\", url], check=True)\n")
        XCTAssertEqual(path, "main.py line 2 opens a URL or file through the open command: subprocess.run([\"/usr/bin/open\", url], check=True). \(why) \(named)")
        let system = await stage("import os\nos.system(f\"open {url!r}\")\n")
        XCTAssertEqual(system, "main.py line 2 opens a URL or file through the open command: os.system(f\"open {url!r}\"). \(why) \(named)")
        let single = await stage("import subprocess\nsubprocess.run(f'open -a Safari {url}', shell=True)\n")
        XCTAssertTrue(single.hasPrefix("main.py line 2 opens a URL or file through the open command: "), single)
        let workspace = await stage("""
        # /// script
        # dependencies = ["pyobjc-framework-Cocoa>=10"]
        # ///
        from AppKit import NSWorkspace
        from Foundation import NSURL
        NSWorkspace.sharedWorkspace().openURL_(NSURL.URLWithString_(url))
        """)
        XCTAssertEqual(workspace, "main.py line 6 opens a URL or file through NSWorkspace: NSWorkspace.sharedWorkspace().openURL_(NSURL.URLWithString_(url)). \(why) \(named)")
        let file = await stage("from AppKit import NSWorkspace\nNSWorkspace.sharedWorkspace().openFile_withApplication_(path, \"Preview\")\n")
        XCTAssertTrue(file.hasPrefix("main.py line 2 opens a URL or file through NSWorkspace: "), file)
        XCTAssertTrue(platform.packages.drafts.isEmpty, "nothing staged")
    }

    /// tester1 round 17 N6: the command as a tuple staged.
    func testOpenAsATupleNamesSystemOpen() async {
        let named = "What it does here is in capabilities_list: opening a URL or a file in its application, or in a named one, is the native capability system.open. Build it with that instead and call gizmos_stage again."
        let run = await stage("import subprocess\nsubprocess.run((\"open\", url))\n")
        XCTAssertEqual(run, "main.py line 2 opens a URL or file through the open command: subprocess.run((\"open\", url)). \(why) \(named)")
        let call = await stage("import subprocess\nsubprocess.call(('open', url))\n")
        XCTAssertTrue(call.hasPrefix("main.py line 2 opens a URL or file through the open command: "), call)
        let held = await stage("import subprocess\ncmd = (\"open\", \"-a\", \"Safari\", url)\nsubprocess.run(cmd)\n")
        XCTAssertTrue(held.hasPrefix("main.py line 2 opens a URL or file through the open command: "), held)
        XCTAssertTrue(platform.packages.drafts.isEmpty, "nothing staged")
    }

    /// A stock's opening price is a key, not the open command.
    func testAKeyNamedOpenStillStages() async {
        let staged = await stage("import json\nquote = json.load(open(\"q.json\"))\nprint(quote[\"open\"], quote['open'], quote.get(\"open\", 0), row.get('open', None))\n")
        XCTAssertEqual(staged, "staged")
    }

    /// NSWorkspace also names the front application, which opens nothing.
    func testNSWorkspaceThatOpensNothingStillStages() async {
        let staged = await stage("from AppKit import NSWorkspace\nprint(NSWorkspace.sharedWorkspace().frontmostApplication().localizedName())\n")
        XCTAssertEqual(staged, "staged")
    }

    /// python's own open reads a file; it is not the open command.
    func testReadingAFileWithOpenStillStages() async {
        let staged = await stage("import json, os\npayload = json.load(open(os.environ[\"GIZMO_INPUT_FILE\"]))\nwith open(\"/tmp/x\") as f: print(f.read())\n")
        XCTAssertEqual(staged, "staged")
    }

    /// Reading where the pointer is posts nothing.
    func testReadingThePointerLocationStillStages() async {
        let staged = await stage("import Quartz\nprint(Quartz.CGEventGetLocation(Quartz.CGEventCreate(None)))\n")
        XCTAssertEqual(staged, "staged")
    }

    /// A helper module beside the entry is a script too.
    func testAHelperModuleIsScannedAndNamedByItsPath() async {
        let refused = await stage("import helpers.ui\n", files: ["helpers/ui.py": "from Foundation import NSAppleScript\n"])
        XCTAssertTrue(refused.hasPrefix("helpers/ui.py line 1 runs AppleScript: from Foundation import NSAppleScript. \(why) Build what it does with the capabilities_list entry that does it"), refused)
    }

    /// The scan reads code: a comment, a shell command that drives nothing,
    /// and a prompt operation's instruction file stay allowed.
    func testWhatDrivesNothingStillStages() async throws {
        let staged = await stage("""
        # /// script
        # requires-python = ">=3.11"
        # ///
        # Reads the setting instead of osascript or PrivateFrameworks, which the guide forbids.
        import json, os, subprocess
        style = subprocess.run(["defaults", "read", "-g", "AppleInterfaceStyle"], capture_output=True, text=True).stdout  # not osascript
        json.dump({"outputs": {"text": style.strip() or "Light"}}, open(os.environ["GIZMO_RESULT_FILE"], "w"))
        """)
        XCTAssertEqual(staged, "staged")

        let prompt = GizmoManifestV2(id: "user.prompt", revision: "1", name: "Prompt", origin: .user,
                                     operations: [.init(id: "run", inputs: [.init(name: "text", type: .text)], outputs: [.init(name: "result", type: .text)],
                                                        execution: .init(runtime: .prompt, entry: "prompt.py"))])
        _ = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: prompt),
                                                                  "files": .object(["prompt.py": .string("Explain what osascript does.")])]), sessionID: "mcp")
    }

    /// Every entry a refusal points at is one capabilities_list lists, and
    /// each sentence names the entries it is recorded under.
    func testEveryNamedEntryIsInTheCatalog() {
        let catalog = Set(GizmoComponentCatalog.nativeCapabilities.keys).union(GizmoComponentCatalog.acquisitions)
        XCTAssertFalse(catalog.contains("window.move"), "the fixture discriminates")
        for need in GizmoScriptScan.needs {
            for entry in need.entries {
                XCTAssertTrue(catalog.contains(entry), "\(entry) is not in capabilities_list")
                // The guide writes delivery.notes as "delivery notes" on an output.
                XCTAssertTrue(need.says.contains(entry) || need.says.contains(entry.replacingOccurrences(of: ".", with: " ")), "\"\(need.says)\" does not name \(entry)")
            }
        }
    }
}
