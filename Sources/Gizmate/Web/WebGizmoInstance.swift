import AppKit
import IOKit.pwr_mgt
import WebKit

/// One loaded page of a web gizmo: the live page of an edge or background
/// gizmo, a ring press, or the preview a save of a ring gizmo renders.
@MainActor
final class WebGizmoInstance: NSObject, WKNavigationDelegate, WKScriptMessageHandler, WKUIDelegate, NSWindowDelegate {
    enum Mode: String {
        /// Edge or background: real, loaded once and kept.
        case live
        /// A ring press: real, gone when it closes.
        case run
        /// A save of a ring gizmo: inputs are samples, nothing reaches the person's apps.
        case preview
    }

    var gizmo: WebGizmo
    /// The size its window opens at: `size` from gizmo.json until the page asks for another
    /// (`resize`, `ui.fit`). Kept, because a page often asks before it has a window.
    private var asked: NSSize?
    private var windowSize: NSSize { asked ?? gizmo.size }
    /// The height the page last asked for (`ui.fit`, `resize`): what a top panel holding it is.
    private(set) var fitHeight: CGFloat?
    let mode: Mode
    /// A second window of a gizmo (`gizmate.openWindow`): its name, the page it shows, and the page that opened it.
    /// It keeps no localStorage of its own, so it cannot write over the main page's.
    var windowName: String?
    var page = "index.html"
    weak var opener: WebGizmoInstance?
    let webView: WebGizmoView
    /// What a ring press captured: the selection and the app it came from.
    var selection = ""
    var source: NSRunningApplication?
    /// Files a Finder Quick Action handed this press: what `finderSelection()` returns.
    var files: [String] = []
    /// The ring choice a press was made with.
    var option: String?
    /// Events the page asked for with `gizmate.on`: "clipboard", "notes", "drop".
    var events = Set<String>() {
        didSet {
            WebGizmos.shared.subscriptionsChanged()
            if events.contains("drop"), webView.onDrop == nil {
                webView.onDrop = { [weak self] paths, point, option in
                    self?.emit("drop", ["paths": paths, "x": point.x, "y": point.y, "option": option])
                }
                webView.onDragHover = { [weak self] point in
                    self?.emit("dragover", point.map { ["x": $0.x, "y": $0.y] as [String: Any] } ?? ["x": NSNull(), "y": NSNull()])
                }
            }
        }
    }
    /// Folders the page watches (`gizmate.watch`), by the page's id for each.
    var folderWatches: [String: FolderWatch] = [:]
    /// The file menu while it is open: its items target it, and AppKit keeps targets weakly.
    var fileMenu: FileActionMenu?
    var live: WebLiveSession?
    /// Programs it spawned, and its keep-awake assertions: both end when it closes.
    var processes: [String: (process: Process, input: Pipe)] = [:]
    var assertions = Set<IOPMAssertionID>()
    var statusItem: GizmoStatusItem?
    /// A screen recording it started (`ScreenRecorder`); stopped, and its file kept, when it closes.
    var recorder: AnyObject?
    /// Secret values this page has read or kept (`gizmate.secrets`): the log shows each as [secret].
    var secrets = Set<String>()
    var hearsClipboard: Bool { events.contains("clipboard") }
    var onClose: (() -> Void)?
    /// Bridge calls waiting on the person (a screen area, the capsule).
    var interacting = 0
    /// Bridge calls in flight, and when the last one started or ended: the
    /// snapshot waits for a page that has stopped asking (an llm answer).
    var pendingCalls = 0 { didSet { lastActivity = Date() } }
    private var lastActivity = Date()

    private var storage: [String: String]
    private var panel: WebGizmoPanel?
    private var parking: NSWindow?
    private var clickMonitor: Any?
    private var closed = false
    private lazy var bridge = WebGizmoBridge(instance: self)

    init(gizmo: WebGizmo, mode: Mode, storage: [String: String]) {
        self.gizmo = gizmo
        self.mode = mode
        self.storage = storage
        let config = WKWebViewConfiguration()
        // A gizmo is the person's own code, from their own disk: it reads any
        // file (a screenshot, a download) and fetches any site, like their shell.
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        config.setValue(true, forKey: "allowUniversalAccessFromFileURLs")
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        // A hidden resident still keeps its timers: a pomodoro on a closed edge.
        config.preferences.inactiveSchedulingPolicy = .none
        // A page without <meta charset> is read as Latin-1, which turns every "—" in a prompt into "â€”".
        let encoding = Selector(("_setDefaultTextEncodingName:"))
        if config.preferences.responds(to: encoding) { config.preferences.perform(encoding, with: "UTF-8") }
        let schemes = WebGizmoSchemes()
        for scheme in WebGizmoSchemes.schemes { config.setURLSchemeHandler(schemes, forURLScheme: scheme) }
        webView = WebGizmoView(frame: NSRect(origin: .zero, size: gizmo.size), configuration: config)
        super.init()
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        config.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: "gizmate")
        config.userContentController.add(self, name: "gizmateLog")
        config.userContentController.add(self, name: "gizmateStore")
    }

    func load() {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: WebGizmoAssets.bridgeScript(gizmo: gizmo, mode: mode, storage: storage, option: option,
                                                                                  window: windowName, windowRadius: webView.windowRadius),
                                              injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if mode != .live { log("[\(mode.rawValue)] loading index.html") }
        let parts = page.split(separator: "?", maxSplits: 1).map(String.init)
        var url = gizmo.folder.appending(path: parts[0])
        // A folder moved or deleted while it reloaded: loading a page that is gone once took WebKit down with it
        // (a web process that failed to launch, 2026-12-11, while evals moved their folders out).
        guard FileManager.default.fileExists(atPath: url.path) else {
            if mode == .preview { dispose() } // nothing will load, so nothing would ever end it
            return
        }
        releasePageResources()
        // A preview whose page never finishes loading still ends (its minute is counted from didFinish).
        if mode == .preview { DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in self?.dispose() } }
        if parts.count > 1, let withQuery = URL(string: url.absoluteString + "?" + parts[1]) { url = withQuery }
        webView.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
    }

    // MARK: - Where the page is shown

    /// An edge tab opened. The same web view every time, so the page keeps its state.
    func viewForDock() -> NSView {
        parking?.orderOut(nil)
        parking = nil
        emit("show", [:])
        return webView
    }

    func showPanel(near point: NSPoint) {
        let panel = WebGizmoPanel(content: webView, size: windowSize, bar: gizmo.name)
        let size = panel.frame.size
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        var origin = NSPoint(x: point.x + 12, y: point.y - size.height - 12)
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        panel.setFrameOrigin(origin)
        panel.onCancel = { [weak self] in self?.close() }
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
        closeOnClickElsewhere()
    }

    /// Every window a ring press opens closes the same way: a click anywhere
    /// else closes it unless it is pinned; its bar's ✕, Esc and ⌘W always do.
    /// A click that picks a screen area belongs to the gizmo asking for it.
    private func closeOnClickElsewhere() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.interacting == 0, self.panel?.pinned != true else { return }
                self.close()
            }
        }
    }

    /// Hidden but rendered, so timers run and a snapshot has pixels.
    func park() {
        guard webView.window == nil || webView.window === parking else { return }
        let window = parking ?? NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: windowSize.width, height: windowSize.height),
                                         styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        // A page on the top panel waits at the top's width, so `ui.fit` measures the height it opens at.
        let size = gizmo.edge != nil && WebGizmos.shared.shows(gizmo, on: .top)
            ? NSSize(width: DockGeometry.topContentWidth, height: windowSize.height) : windowSize
        window.setContentSize(size)
        webView.frame = NSRect(origin: .zero, size: size)
        window.contentView = webView
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.orderFrontRegardless()
        parking = window
    }

    func resize(_ size: NSSize) {
        // A side panel is the dock's size; the top one is as tall as the page asks, and a window keeps all of it.
        if fitHeight != size.height {
            fitHeight = size.height
            if mode == .live { WebGizmos.shared.refit(gizmo) }
        }
        if gizmo.edge == nil { asked = size }
        guard let panel else {
            // No window yet: the parked page takes the size, so preview.png shows the window that
            // will open, and `showPanel`/`showFloating` open it at `windowSize`. A docked page is the dock's.
            if asked == size, let parking, webView.window === parking { parking.setContentSize(size); webView.frame = NSRect(origin: .zero, size: size) }
            return
        }
        let top = panel.frame.maxY
        panel.setContentSize(NSSize(width: size.width, height: size.height + panel.barHeight))
        panel.setFrameOrigin(NSPoint(x: panel.frame.minX, y: top - panel.frame.height))
    }

    func hidePanel() {
        panel?.orderOut(nil)
    }

    /// A window of the gizmo's own (a resident with no edge, or a ring press
    /// asking for more than its window at the pointer), shaped by `show({...})`:
    /// where it sits, its level, glass or bare page, clicks taken or passed through.
    /// It stays until it hides itself or Esc. A placement given again moves it.
    func showFloating(_ options: [String: Any]) {
        let key = desktopKey
        let spot = key.flatMap { WebGizmos.shared.layout.desktop[$0] }
        let glass = options["glass"] as? Bool ?? (key == nil || gizmo.glass)
        if let panel, panel.glass != glass {
            panel.close()
            self.panel = nil
        }
        if panel == nil {
            parking?.orderOut(nil)
            parking = nil
            // A ring press's window wears the same bar as the one at the pointer.
            let panel = WebGizmoPanel(content: webView, size: windowSize, glass: glass, bar: mode == .run && glass ? gizmo.name : nil)
            // A desktop window stays put like a widget: Esc does not send it away.
            panel.onCancel = key != nil ? nil : mode == .run ? { [weak self] in self?.close() } : { [weak panel] in panel?.orderOut(nil) }
            panel.delegate = self
            InvisibilityState.apply(to: panel)
            self.panel = panel
        }
        guard let panel else { return }
        if let hidden = options["private"] as? Bool { panel.sharingType = hidden ? .none : InvisibilityState.currentSharingType }
        panel.level = switch options["level"] as? String ?? (key == nil ? nil : spot?.onTop == true ? "top" : "desktop") {
        case "overlay": .screenSaver
        case "desktop": Self.desktopLevel
        case "wallpaper": Self.wallpaperLevel
        case "normal": .normal
        default: .statusBar
        }
        if options["level"] as? String == "wallpaper" {
            // Part of the desktop picture: Mission Control and Show Desktop leave it where it is.
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            panel.hasShadow = false
        }
        if key != nil {
            // Like a widget: stays through Show Desktop and Mission Control, on every Space.
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
            webView.menuItems = { [weak self] in self?.desktopMenu() ?? [] }
        }
        panel.ignoresMouseEvents = options["clickThrough"] as? Bool ?? false
        var options = options
        if key != nil, !panel.isVisible, options["frame"] == nil, options["at"] == nil {
            if let spot { options["frame"] = ["x": spot.x, "y": spot.y, "width": spot.width, "height": spot.height] } else { options["at"] = "center" }
        }
        if !panel.isVisible || options["frame"] != nil || options["at"] != nil || options["screen"] != nil {
            Self.place(panel, options)
        }
        if mode == .run, panel.hasBar {
            if options["pinned"] as? Bool == true { panel.pinned = true }
            panel.makeKeyAndOrderFront(nil)
            closeOnClickElsewhere()
        } else {
            panel.orderFrontRegardless()
        }
        emit("show", [:])
    }

    static let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    /// Over the desktop picture, under Finder's icons: a live wallpaper.
    static let wallpaperLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)

    /// A desktop gizmo's window, or one it opened: its key in layout.json's `desktop`.
    var desktopKey: String? {
        guard mode == .live, gizmo.onDesktop else { return nil }
        return windowName.map { "\(gizmo.id)/\($0)" } ?? gizmo.id
    }

    /// layout.json changed (the person's menu, the Edges page, an agent): the window follows it.
    func applyDesktopSpot() {
        // Never while the person is dragging it: an older write's echo would pull it back.
        guard let key = desktopKey, let panel, panel.isVisible, NSEvent.pressedMouseButtons & 1 == 0,
              let spot = WebGizmos.shared.layout.desktop[key] else { return }
        panel.level = spot.onTop == true ? .statusBar : Self.desktopLevel
        let rect = WindowsComponent.flipped(CGRect(x: spot.x, y: spot.y, width: spot.width, height: spot.height))
        if panel.frame.integral != rect.integral { panel.setFrame(rect, display: true) }
    }

    private func desktopMenu() -> [NSMenuItem] {
        guard let key = desktopKey else { return [] }
        let library = WebGizmos.shared
        let onTop = library.layout.desktop[key]?.onTop == true
        var items: [NSMenuItem] = [ActionMenuItem("Keep on Top", checked: onTop) { [weak self] in
            guard let self, let frame = self.frameJSON else { return }
            library.setDesktopSpot(key, frame: frame, onTop: !onTop)
        }]
        if windowName == nil {
            items.append(ActionMenuItem("Remove from Desktop") { [gizmo] in
                // After the menu is gone: this closes the very page whose menu it is.
                DispatchQueue.main.async {
                    var layout = library.layout
                    layout.setOn(gizmo.id, false, slotCount: RingLayout.slotCount)
                    library.updateLayout(layout)
                }
            })
        }
        return items
    }

    private static func place(_ panel: NSPanel, _ options: [String: Any]) {
        let screens = NSScreen.screens, pointer = NSEvent.mouseLocation
        guard let screen = (options["screen"] as? Int).flatMap({ screens.indices.contains($0) ? screens[$0] : nil })
                ?? screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        if options["frame"] as? String == "screen" {
            return panel.setFrame(screen.frame, display: true)
        }
        if let frame = options["frame"] as? [String: Any] {
            // Points from the top-left of the main display, as windows.list gives them; flipping is its own inverse.
            let now = WindowsComponent.flipped(panel.frame)
            func value(_ key: String, _ fallback: CGFloat) -> CGFloat { (frame[key] as? NSNumber).map { CGFloat($0.doubleValue) } ?? fallback }
            let rect = CGRect(x: value("x", now.minX), y: value("y", now.minY), width: value("width", now.width), height: value("height", now.height))
            return panel.setFrame(WindowsComponent.flipped(rect), display: true)
        }
        let visible = screen.visibleFrame, size = panel.frame.size
        let at = options["at"] as? String ?? "pointer"
        var origin = switch at {
        case "bottomRight": NSPoint(x: visible.maxX - size.width - 20, y: visible.minY + 20)
        case "center": NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
        case "top": NSPoint(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 8)
        case "bottom": NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 20)
        default: NSPoint(x: pointer.x + 12, y: pointer.y - size.height - 12)
        }
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        panel.setFrameOrigin(origin)
    }

    func hideFloating() {
        panel?.orderOut(nil)
    }

    /// A hidden ring press that decides to show itself after all.
    func showIfHidden() {
        guard mode == .run, panel == nil else { return }
        parking?.orderOut(nil)
        parking = nil
        showPanel(near: NSEvent.mouseLocation)
    }

    func close() {
        guard !closed else { return }
        if mode == .preview { log("[preview] close() called; a real run's window would close here"); return }
        dispose()
    }

    /// Lets go of everything the page holds. A preview ends here too, after its minute: its page's
    /// `close()` is only pretend, and skipping this left the web view (and its WebContent process)
    /// held for good by the message handlers below, one per ring gizmo per launch.
    func dispose() {
        guard !closed else { return }
        closed = true
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        // Out of its window first: a closed window AppKit still holds kept the web view (and its
        // WebContent process) alive after this instance had gone.
        webView.removeFromSuperview()
        panel?.close()
        parking?.close()
        parking = nil
        webView.stopLoading()
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        releasePageResources()
        // A recording and the programs it started outlive a reload on purpose (Screen Recorder
        // picks its recording up again; a save must not kill a brew upgrade), but not the gizmo.
        processes.values.forEach { $0.process.terminate() }
        processes = [:]
        if #available(macOS 15.0, *), let recording = recorder as? ScreenRecorder { Task { _ = try? await recording.stop() } }
        recorder = nil
        WebGizmos.shared.windows(openedBy: self).forEach { $0.close() }
        onClose?()
    }

    /// What a page holds that only that page can end. A save reloads a resident into this same
    /// instance, so the old page's watches, power assertions and key rules went on with no page
    /// left to end them: Keep Awake held the display awake past its time, Folder Hub added a
    /// watch (and a file descriptor) per save, and Tone Check held Return for a page that was gone.
    private func releasePageResources() {
        if !events.isEmpty { events = [] }
        live?.stop()
        live = nil
        assertions.forEach { IOPMAssertionRelease($0) }
        assertions = []
        KeyHold.remove(for: self)
        statusItem?.remove()
        statusItem = nil
        folderWatches.values.forEach { $0.stop() }
        folderWatches = [:]
    }

    /// Its own window's frame, in points from the top-left of the main display; nil while it has none.
    var frameJSON: [String: Any]? {
        guard let window = panel ?? webView.window, window !== parking else { return nil }
        let frame = WindowsComponent.flipped(window.frame)
        return ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height]
    }

    nonisolated func windowDidMove(_ notification: Notification) { MainActor.assumeIsolated { framed() } }
    nonisolated func windowDidResize(_ notification: Notification) { MainActor.assumeIsolated { framed() } }

    private func framed() {
        guard let frame = frameJSON else { return }
        emit("frame", frame)
        if let key = desktopKey { WebGizmos.shared.setDesktopSpot(key, frame: frame) }
    }

    // MARK: - Page to app

    func emit(_ event: String, _ data: [String: Any]) {
        webView.callAsyncJavaScript("window.gizmate && window.gizmate._emit(event, data)",
                                    arguments: ["event": event, "data": data], in: nil, in: .page, completionHandler: nil)
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.isFileURL == true else { return }
            if message.name == "gizmateStore", let json = message.body as? String,
               let values = try? JSONDecoder().decode([String: String].self, from: Data(json.utf8)) {
                storage = values
                if mode != .preview, windowName == nil { WebGizmos.shared.saveStorage(gizmo, values) }
            } else if let body = message.body as? [String: Any] {
                log("\(body["level"] as? String ?? "log"): \(body["text"] as? String ?? "")")
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated {
            log("page loaded")
            lastActivity = Date()
            // A press's own run is not pictured: preview.png is the preview's or the resident's,
            // and encoding one on main was a hitch just as the person starts to read the answer.
            // A second window (`openWindow`) shows real content too, and is not the gizmo's picture.
            if mode != .run, windowName == nil { snapshotWhenSettled(since: Date()) }
            if mode == .preview {
                DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.dispose() }
            } else if mode == .run, !gizmo.window {
                // A hidden press that never calls close() must not live forever.
                DispatchQueue.main.asyncAfter(deadline: .now() + 600) { [weak self] in self?.close() }
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { log("error: navigation failed: \(error.localizedDescription)") }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { log("error: index.html did not load: \(error.localizedDescription)") }
    }

    /// The bridge only ever serves this gizmo's own files: a link to the web
    /// opens in the browser instead of replacing the gizmo with a site.
    nonisolated func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                             decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        MainActor.assumeIsolated {
            guard let url = action.request.url, action.targetFrame?.isMainFrame != false else { return decisionHandler(.allow) }
            if url.isFileURL || url.scheme == "about" { return decisionHandler(.allow) }
            if action.navigationType == .linkActivated { NSWorkspace.shared.open(url) }
            decisionHandler(.cancel)
        }
    }

    /// The camera and the microphone for `getUserMedia`: the gizmo is the
    /// person's own page, so Gizmate's own permission is the only question.
    nonisolated func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                             type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        MainActor.assumeIsolated { decisionHandler(frame.request.url?.isFileURL == true ? .grant : .deny) }
    }

    // MARK: - What the agent reads back

    func log(_ line: String) {
        Self.writeLog(gizmo.log, fresh: false, redacted(line))
    }

    func redacted(_ text: String) -> String {
        secrets.filter { $0.count >= 4 }.reduce(text) { $0.replacingOccurrences(of: $1, with: "[secret]") }
    }

    /// Strings anywhere in a call's arguments or result, with secrets taken out
    /// before the log shortens them (a cut could leave half of one).
    func redacted(_ value: Any?) -> Any? {
        guard !secrets.isEmpty else { return value }
        if let text = value as? String { return redacted(text) }
        if let map = value as? [String: Any] { return map.mapValues { redacted($0) ?? NSNull() } }
        if let list = value as? [Any] { return list.map { redacted($0) ?? NSNull() } }
        return value
    }

    static func writeLog(_ url: URL, fresh: Bool, _ line: String) {
        let stamp = Date().formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
        let data = Data("[\(stamp)] \(line)\n".utf8)
        // Off main, in order: every bridge call logs, and six file operations each on main
        // were a steady drip of stalls under a busy page (a stream, a resize per token).
        logQueue.async { append(data, to: url, fresh: fresh) }
    }

    private static let logQueue = DispatchQueue(label: "com.gizmate.app.gizmo-log", qos: .utility)

    nonisolated private static func append(_ data: Data, to url: URL, fresh: Bool) {
        // Not intermediate: a gizmo still running while its folder is deleted must not bring the folder back.
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: false)
        // ponytail: capped by truncation at 1 MB; rotate if anyone reads old runs.
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        if fresh || size > 1_000_000 || !FileManager.default.fileExists(atPath: url.path) {
            try? data.write(to: url)
        } else if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        }
    }

    /// Once no bridge call has been in flight for a second, or after 30 s.
    private func snapshotWhenSettled(since loaded: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, !self.closed else { return }
            let settled = self.pendingCalls == 0 && Date().timeIntervalSince(self.lastActivity) >= 1
            if settled || Date().timeIntervalSince(loaded) > 30 { self.snapshot() } else { self.snapshotWhenSettled(since: loaded) }
        }
    }

    /// `.gizmate/preview.png`: what the page drew, on the dark surface it sits on.
    private func snapshot() {
        guard !closed else { return }
        if webView.window == nil { park() }
        let url = gizmo.folder.appending(path: ".gizmate/preview.png")
        webView.takeSnapshot(with: nil) { [weak self] image, error in
            MainActor.assumeIsolated {
                // A newer save's preview replaced this one while it was being pictured: its older picture must not win.
                guard let self, !self.closed else { return }
                guard let image else { return self.log("snapshot failed: \(error?.localizedDescription ?? "no image")") }
                let size = image.size
                let composed = NSImage(size: size, flipped: false) { rect in
                    NSColor(white: 0.13, alpha: 1).setFill()
                    rect.fill()
                    image.draw(in: rect)
                    return true
                }
                guard let tiff = composed.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: false)
                // A picture that did not land must not be marked as the preview's.
                guard (try? png.write(to: url, options: .atomic)) != nil else { return self.log("snapshot failed: preview.png could not be written") }
                // Only a preview's picture may stand in for a preview at launch: before 2026-12-14 a ring
                // press's real run wrote preview.png too, with whatever the person had selected.
                if self.mode == .preview { try? Data().write(to: url.deletingLastPathComponent().appending(path: "preview-rendered")) }
                self.log("wrote .gizmate/preview.png (\(Int(size.width))×\(Int(size.height)))")
                // A resident's page leaves the parking window once it is pictured: a page
                // nobody can see reports itself hidden, so it can stop work only a viewer needs.
                if self.mode == .live, let parking = self.parking {
                    self.webView.removeFromSuperview()
                    parking.close()
                    self.parking = nil
                }
            }
        }
    }
}

/// A ring press's window, at the pointer, on the same dark glass as the edges.
final class WebGizmoPanel: NSPanel {
    var onCancel: (() -> Void)?
    /// False: the bare page, no glass and no shadow, for an overlay that draws only its marks.
    let glass: Bool
    /// A ring tool's window carries Gizmate's bar above the page: ✕, its name, a pin.
    static let barHeight: CGFloat = 28
    /// macOS 26's radius for a window with a toolbar, less its 2pt bezel. The page's 12pt gutter
    /// leaves 12pt, so a 24pt capsule (a search field) at the page's edge is concentric with it.
    static let cornerRadius: CGFloat = 24
    private(set) var barHeight: CGFloat = 0
    var hasBar: Bool { barHeight > 0 }
    private weak var bar: WebGizmoWindowBar?
    /// Pinned, it stays when the person clicks elsewhere; ✕, Esc and ⌘W still close it.
    var pinned = false { didSet { bar?.refresh() } }

    init(content: NSView, size: NSSize, glass: Bool = true, bar title: String? = nil) {
        self.glass = glass
        let barHeight = glass && title != nil ? Self.barHeight : 0
        let size = NSSize(width: size.width, height: size.height + barHeight)
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        self.barHeight = barHeight
        isFloatingPanel = true
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // The page has the keyboard from the moment it shows: ⌘C in a thumbnail or a result works
        // without a click into it first. Keys it leaves alone (Esc) still reach the window.
        initialFirstResponder = content
        guard glass else {
            hasShadow = false
            content.frame = NSRect(origin: .zero, size: size)
            content.autoresizingMask = [.width, .height]
            contentView = content
            return
        }
        let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.roundCorners(Self.cornerRadius, continuous: true)
        glass.autoresizingMask = [.width, .height]
        content.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height - barHeight)
        content.autoresizingMask = [.width, .height]
        glass.addSubview(content)
        if let title, barHeight > 0 {
            let bar = WebGizmoWindowBar(title: title, panel: self)
            bar.frame = NSRect(x: 0, y: size.height - barHeight, width: size.width, height: barHeight)
            bar.autoresizingMask = [.width, .minYMargin]
            glass.addSubview(bar)
            self.bar = bar
        }
        contentView = glass
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // keyCode, not characters: ⌘W must work on a Russian or Korean layout.
        if event.modifierFlags.contains(.command), event.keyCode == 13 { onCancel?(); return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// The bar on top of every window a ring press opens, laid out as a macOS
/// panel's: close on the leading side, the tool's name in the middle, a pin on
/// the trailing side. Pressing the bar anywhere else moves the window.
final class WebGizmoWindowBar: NSView {
    private weak var panel: WebGizmoPanel?
    private let pin = FirstClickButton()

    init(title: String, panel: WebGizmoPanel) {
        self.panel = panel
        super.init(frame: .zero)
        let close = FirstClickButton()
        Self.style(close, symbol: "xmark", tip: "Close (⌘W)")
        close.target = self
        close.action = #selector(closeWindow)
        pin.target = self
        pin.action = #selector(togglePin)
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        for view in [close, label, pin] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            close.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            close.centerYAnchor.constraint(equalTo: centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: 20), close.heightAnchor.constraint(equalToConstant: 20),
            pin.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            pin.centerYAnchor.constraint(equalTo: centerYAnchor),
            pin.widthAnchor.constraint(equalToConstant: 20), pin.heightAnchor.constraint(equalToConstant: 20),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: close.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: pin.leadingAnchor, constant: -8),
        ])
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    private static func style(_ button: NSButton, symbol: String, tip: String, tint: NSColor = .secondaryLabelColor) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = tint
        button.toolTip = tip
    }

    func refresh() {
        let pinned = panel?.pinned ?? false
        Self.style(pin, symbol: pinned ? "pin.fill" : "pin",
                   tip: pinned ? "Pinned: stays open until you close it" : "Pin: keep open when you click elsewhere",
                   tint: pinned ? .controlAccentColor : .secondaryLabelColor)
    }

    @objc private func closeWindow() { panel?.onCancel?() }
    @objc private func togglePin() { panel?.pinned.toggle() }

    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A button that acts on the click that also brings its window forward.
private final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
