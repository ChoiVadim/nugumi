import AppKit
import ApplicationServices
import GizmateToolAgentCore

/// The `frontWindow` acquisition: what the front application is showing,
/// read through Accessibility. The app's name and bundle id, its focused
/// window's title, and the page address and readable text when it is a
/// browser.
///
/// tester1 round 8, request 4: "copy the selection as a Markdown quote with
/// a link to this page" could not be built, because the only route a script
/// had to the browser's tab was AppleScript, and that raises a macOS
/// Automation prompt in the terminal's name that no agent can answer, no
/// headless preview can pass, and that outlives the run (N2). This rides on
/// the Accessibility grant Gizmate already holds, the way the selection and
/// the page summary do, and asks nobody anything. Round 18, request 1:
/// "summarise the page I am reading" got the address and the title and
/// nothing to read, so the person had to select the page first; the record
/// now carries the page's text, the way the ring's page summary reads it.
enum FrontWindowReader {
    static let acquisition = "frontWindow"

    /// What the record carries, for the guide and the diagnostics.
    static let shape = "{app, bundleID, title, url, text, textNote, path, selection}"

    /// Why a record from an app that is no browser has no text.
    static func noBrowserNote(_ app: String) -> String {
        "\(app) is not a browser, so there is no page text; text is read from the page a browser shows."
    }

    static let finderBundleID = "com.apple.finder"

    static let accessibilityOffReason = "Accessibility is off for Gizmate, so the front window cannot be read. Turn it on in System Settings › Privacy & Security › Accessibility."

    static func unavailableReason(accessibilityTrusted: Bool) -> String? {
        accessibilityTrusted ? nil : accessibilityOffReason
    }

    /// One record: `app` and `title` are always present (the title empty
    /// when the window has none), `bundleID` when the app has one, `url`
    /// and `text` only when the app is a browser and its page has them,
    /// `textNote` when the text was cut, when the page has none, or when
    /// the app is no browser, and in Finder `path`, the front window's
    /// folder, and `selection`, the selected items' paths (tester1 round
    /// 12, request 8: "the front Finder folder" had only the window's
    /// title, the folder's name).
    static func value(from source: FrontWindowSource) throws -> GizmoValueV2 {
        guard let app = source.frontmostApplication() else { throw GizmoPlatformError.missingInput(acquisition) }
        var record: [String: GizmoValueV2] = ["app": .string(app.name), "title": .string(source.windowTitle(pid: app.pid) ?? "")]
        if let bundleID = app.bundleID { record["bundleID"] = .string(bundleID) }
        if let page = source.page(pid: app.pid, bundleID: app.bundleID) {
            if let url = page.url { record["url"] = .string(url) }
            if let text = page.text { record["text"] = .string(text) }
            if let note = page.textNote { record["textNote"] = .string(note) }
        } else {
            record["textNote"] = .string(noBrowserNote(app.name))
        }
        if app.bundleID == finderBundleID {
            if let path = source.finderFolder(pid: app.pid) { record["path"] = .string(path) }
            record["selection"] = .array(source.finderSelection(pid: app.pid).map(GizmoValueV2.string))
        }
        return .object(record)
    }
}

struct FrontWindowApplication: Equatable, Sendable {
    var name: String
    var bundleID: String?
    var pid: pid_t
}

/// Where the reader gets its facts, so a test can hand it a browser without
/// one being in front.
protocol FrontWindowSource: Sendable {
    func frontmostApplication() -> FrontWindowApplication?
    func windowTitle(pid: pid_t) -> String?
    /// The page a browser's front window shows, its address and text; nil
    /// when the app is no browser.
    func page(pid: pid_t, bundleID: String?) -> BrowserPage?
    /// The folder Finder's front window shows, as a path; nil for a view
    /// that is no folder (Recents, a search).
    func finderFolder(pid: pid_t) -> String?
    /// The items selected in Finder, as paths; empty when none.
    func finderSelection(pid: pid_t) -> [String]
}

/// The application in front of the person, remembered past Gizmate's own
/// activation. A consent card or a panel makes Gizmate the active app, and
/// the read happens after it: reading "the front app" then would read
/// Gizmate, the same trap the selection snapshot fell into (7315d50).
@MainActor
final class FrontApplicationTracker {
    static let shared = FrontApplicationTracker()

    private var lastOther: NSRunningApplication?
    private var observation: NSObjectProtocol?

    /// Seeds from whatever is in front now and follows every activation
    /// after. Idempotent.
    func start(workspace: NSWorkspace = .shared) {
        guard observation == nil else { return }
        remember(workspace.frontmostApplication)
        observation = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: workspace, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor in self?.remember(app) }
        }
    }

    private func remember(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        lastOther = app
    }

    /// The front app, or the one that was in front before Gizmate took over.
    func current(workspace: NSWorkspace = .shared) -> FrontWindowApplication? {
        let front = workspace.frontmostApplication
        let app = front.flatMap { $0.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : $0 } ?? lastOther
        guard let app, !app.isTerminated else { return nil }
        return .init(name: app.localizedName ?? app.bundleIdentifier ?? "?", bundleID: app.bundleIdentifier, pid: app.processIdentifier)
    }
}

/// The Accessibility-backed source. The application is taken on the main
/// actor when the source is made; the window and page reads are blocking
/// AX round-trips and belong off the main thread.
struct AccessibilityFrontWindowSource: FrontWindowSource {
    let front: FrontWindowApplication?
    /// Finder's selection is one Apple event, read on the main actor before
    /// the source goes off it (the same Automation grant finderSelection
    /// asks for, once); the folder comes through Accessibility.
    var finderSelectionPaths: [String] = []

    func frontmostApplication() -> FrontWindowApplication? { front }

    private func focusedWindow(pid: pid_t) -> AXUIElement? {
        var win: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute as CFString, &win) == .success,
              let winEl = win, CFGetTypeID(winEl) == AXUIElementGetTypeID() else { return nil }
        return (winEl as! AXUIElement)
    }

    func windowTitle(pid: pid_t) -> String? {
        guard let window = focusedWindow(pid: pid) else { return nil }
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title) == .success else { return nil }
        return title as? String
    }

    /// A Finder window's document is its folder, as a file URL.
    func finderFolder(pid: pid_t) -> String? {
        guard let window = focusedWindow(pid: pid) else { return nil }
        var document: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXDocumentAttribute as CFString, &document) == .success else { return nil }
        let string = (document as? URL)?.absoluteString ?? document as? String
        guard let string, let url = URL(string: string), url.isFileURL else { return nil }
        return url.path
    }

    func finderSelection(pid: pid_t) -> [String] { finderSelectionPaths }

    func page(pid: pid_t, bundleID: String?) -> BrowserPage? {
        guard BrowserPageReader.isBrowser(bundleID) else { return nil }
        return BrowserPageReader.page(pid: pid)
    }
}
