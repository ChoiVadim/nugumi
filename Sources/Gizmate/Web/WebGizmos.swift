import AppKit
import Combine
import CoreServices

@MainActor
final class WebGizmos: ObservableObject {
    static let shared = WebGizmos()

    let root = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Gizmos", directoryHint: .isDirectory)
    weak var app: GizmateApp?
    private(set) var gizmos: [String: WebGizmo] = [:]
    /// Bumped whenever a gizmo or the layout changes, so the Ring and Edges
    /// pages redraw on an agent's edit as on their own.
    @Published private(set) var revision = 0
    /// `places(of:)`'s answers for one revision.
    var placed: (revision: Int, places: [String: [String]]) = (-1, [:])
    /// Edge and background gizmos: one page each, alive while the app runs.
    private var live: [String: WebGizmoInstance] = [:]
    /// Ring presses still open, and the preview a save of a ring gizmo renders.
    private var transient: [ObjectIdentifier: WebGizmoInstance] = [:]
    private var stream: FSEventStreamRef?
    private var pending: Set<String> = []
    private var settle: DispatchWorkItem?
    private var spotWrite: DispatchWorkItem?
    private var storages: [String: [String: String]] = [:]
    private var options: [String: [WebGizmo.Option]] = [:]
    /// The shared one: the selection reader's ⌘C and restore are muted on `.shared`, and a
    /// second watcher here heard them as copies the person made.
    private let clipboard = ClipboardWatcher.shared
    private(set) var layout = WebGizmoLayout()
    var notesWatch: AnyCancellable?
    var allInstances: [WebGizmoInstance] { Array(live.values) + Array(transient.values) }

    func start(app: GizmateApp) {
        self.app = app
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        WebGizmoLibrary.seed(into: root)
        WebGizmoAssets.writeAgentFiles(into: root)
        clipboard.onChange = { [weak self] change in self?.clipboardChanged(change) }
        watchNotes(app.notesStore)
        SystemEventsHub.shared.start()
        // A new accent colour reaches the pages that are open, not only the next to load.
        NotificationCenter.default.addObserver(forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let js = "document.documentElement.style.setProperty('--accent','\(WebGizmoAssets.accentHex)')"
                WebGizmos.shared.allInstances.forEach { $0.webView.evaluateJavaScript(js) }
            }
        }
        watch()
        loadLayout()
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        batched { ids.filter { !$0.hasPrefix(".") && !$0.contains(".") }.forEach { reload($0, launching: true) } }
    }

    // MARK: - Where they live

    func dockItems(on edge: DockEdge) -> [DockItem] {
        let named = layout.ids(on: edge)
        let mine = gizmos.values.filter { shows($0, on: edge) }
        let ordered = mine.sorted { a, b in
            let (i, j) = (named.firstIndex(of: a.id) ?? .max, named.firstIndex(of: b.id) ?? .max)
            return i != j ? i < j : a.name < b.name
        }
        return ordered.compactMap { gizmo in
            guard let instance = live[gizmo.id] else { return nil }
            // As tall as the page says when it calls `ui.fit`; otherwise its own `size`, or the top's
            // default for a side gizmo moved up, which would carry the side's full height.
            let height = gizmo.places.contains(.top) ? gizmo.size.height : DockGeometry.topDefaultHeight
            // A tool whose page hears drops takes files dropped on its tab: from Finder, or from the tool beside it.
            let receive: (([String]) -> Void)? = instance.events.contains("drop")
                ? { [weak instance] paths in instance?.emit("drop", ["paths": paths, "x": 0, "y": 0, "option": false, "tab": true]) } : nil
            return DockItem(id: Self.dockID(gizmo.id), title: gizmo.name, icon: gizmo.icon,
                            preferredTopHeight: edge == .top ? { [weak instance] _ in instance?.fitHeight ?? height } : nil, receiveFiles: receive,
                            reshow: { [weak instance] in instance?.emit("show", [:]) }) { instance.viewForDock() }
        }
    }

    static func dockID(_ id: String) -> String { "web.\(id)" }

    /// Whether `edge`'s dock holds the gizmo: the layout names it there, or its own `place` does and nothing moved it.
    func shows(_ gizmo: WebGizmo, on edge: DockEdge) -> Bool {
        layout.ids(on: edge).contains(gizmo.id) || (gizmo.edge == edge && !layout.off.contains(gizmo.id)
                                                     && !layout.names(gizmo.id, onAnEdgeOtherThan: edge))
    }

    /// A top tool's page measured itself again (`ui.fit`): its open panel takes the new height.
    func refit(_ gizmo: WebGizmo) {
        app?.dockControllers.first { $0.edge == .top }?.refit(itemID: Self.dockID(gizmo.id))
    }

    /// The ids an edge shows now, in order: the layout's and the ones their own `place` puts there.
    func edgeIDs(_ edge: DockEdge) -> [String] {
        dockItems(on: edge).map { String($0.id.dropFirst("web.".count)) }
    }

    /// Ring gizmos for the app, and the page, the person is in now. The page's address is read only
    /// when some gizmo names `sites`, so a ring without one opens as fast as ever.
    func ringGizmos(front: NSRunningApplication?) -> [WebGizmo] {
        let candidates = gizmos.values.filter { $0.onRing && ($0.apps.isEmpty || $0.apps.contains(front?.bundleIdentifier ?? "")) }
        let url = candidates.contains { !$0.sites.isEmpty } ? Self.pageURL(front) : nil
        return candidates.filter { $0.showsOn(url) }.sorted { $0.name < $1.name }
    }

    /// The front browser window's address: its AXDocument (Safari and the Chromium browsers, ~20 ms),
    /// else the browser's own dictionary (Arc gives no AXDocument).
    static func pageURL(_ app: NSRunningApplication?) -> URL? {
        guard let app, let id = app.bundleIdentifier, BrowserComponent.browsers.contains(where: { $0.id == id }) else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.2)
        var window: CFTypeRef?, document: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &window) == .success, let window,
           AXUIElementCopyAttributeValue(window as! AXUIElement, kAXDocumentAttribute as CFString, &document) == .success,
           let address = document as? String, let url = URL(string: address) {
            return url
        }
        let tab = id == "com.apple.Safari" ? "current tab" : "active tab"
        let script = NSAppleScript(source: "tell application id \"\(id)\" to get URL of \(tab) of front window")
        return script?.executeAndReturnError(nil).stringValue.flatMap(URL.init(string:))
    }

    func ringOptions(_ gizmo: WebGizmo) -> [WebGizmo.Option] {
        options[gizmo.id] ?? gizmo.options
    }

    func setOptions(_ gizmo: WebGizmo, _ values: [WebGizmo.Option]) {
        options[gizmo.id] = values
        try? FileManager.default.createDirectory(at: gizmo.optionsFile.deletingLastPathComponent(), withIntermediateDirectories: false) // a deleted gizmo stays deleted
        try? JSONEncoder().encode(values).write(to: gizmo.optionsFile, options: .atomic)
    }

    // MARK: - Running

    /// A ring press or a shortcut. The selection is read before anything of
    /// ours is on screen, so the read goes to the app the person was in. A
    /// resident hears it as a `press` event on the page it already has; any
    /// other gizmo gets a fresh page.
    func press(_ gizmo: WebGizmo, option: String? = nil, armedText: String = "", extra: [String: Any] = [:], files: [String] = []) {
        guard let app else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let source = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        let armed = armedText.isEmpty ? (app.translateButtonController?.selectedText ?? "") : armedText
        Task { @MainActor in
            let selection = armed.isEmpty && gizmo.readsSelection ? await self.readSelectionNow() : armed
            if gizmo.resident, let instance = self.live[gizmo.id] {
                instance.source = source
                instance.selection = selection
                instance.log("press\(option.map { " (\($0))" } ?? "")")
                instance.emit("press", ["selection": selection, "option": option ?? NSNull(),
                                        "app": ["name": source?.localizedName ?? "", "bundleID": source?.bundleIdentifier ?? ""]].merging(extra) { $1 })
                return
            }
            let instance = WebGizmoInstance(gizmo: gizmo, mode: .run, storage: self.storage(gizmo))
            instance.selection = selection
            instance.source = source
            instance.option = option
            instance.files = files
            self.keep(instance)
            instance.load()
            if gizmo.window { instance.showPanel(near: NSEvent.mouseLocation) } else { instance.park() }
        }
    }

    /// `gizmate://run/<id>?text=…&option=…` presses a gizmo as its ring button would, text standing for the
    /// selection; `gizmate://show/<id>` opens its edge panel, or a background gizmo's window.
    @discardableResult
    func openURL(_ url: URL) -> Bool {
        guard url.scheme == "gizmate", let id = url.pathComponents.dropFirst().first, let gizmo = gizmos[id] else { return false }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
        switch url.host {
        case "run":
            let files = (query["files"] ?? "").split(separator: "\n").map(String.init)
            press(gizmo, option: query["option"], armedText: query["text"] ?? "", extra: ["url": url.absoluteString, "query": query, "files": files],
                  files: files)
            return true
        case "show":
            if gizmo.edge != nil { return show(gizmo) }
            guard let instance = live[gizmo.id] else { return false }
            instance.showFloating([:])
            return true
        default:
            return false
        }
    }

    /// A resident's edge panel, opened and given the keyboard.
    @discardableResult
    func show(_ gizmo: WebGizmo) -> Bool {
        guard let app else { return false }
        let edge = DockEdge.allCases.first { dockItems(on: $0).contains { $0.id == Self.dockID(gizmo.id) } }
        guard let edge, let dock = app.dockControllers.first(where: { $0.edge == edge }) else { return false }
        return dock.reveal(itemID: Self.dockID(gizmo.id))
    }

    /// A resident's edge panel, put away at once if it is open.
    func hide(_ gizmo: WebGizmo) -> Bool {
        app?.dockControllers.map { $0.dismiss(itemID: Self.dockID(gizmo.id)) }.contains(true) ?? false
    }

    func readSelectionNow() async -> String {
        guard let app, app.accessibilityIsTrusted() else { return "" }
        try? await Task.sleep(nanoseconds: 50_000_000)
        let context: SelectedTextContext? = await withCheckedContinuation { continuation in
            app.selectionReader.readSelectedTextContext(allowClipboardFallback: true) { continuation.resume(returning: $0) }
        }
        return context?.text ?? ""
    }

    /// `gizmate.openWindow`: a second page of a gizmo in a window of its own, made once per name.
    func openWindow(from opener: WebGizmoInstance, name: String, page: String, options: [String: Any]) throws -> String {
        let file = page.split(separator: "?").first.map(String.init) ?? page
        guard FileManager.default.fileExists(atPath: opener.gizmo.folder.appending(path: file).path) else {
            throw WebGizmo.Problem("openWindow: there is no \(file) in the gizmo's folder")
        }
        let window = self.window(opener.gizmo.id, name) ?? {
            let window = WebGizmoInstance(gizmo: opener.gizmo, mode: .live, storage: storage(opener.gizmo))
            window.windowName = name
            window.page = page
            window.opener = opener
            keep(window)
            window.load()
            return window
        }()
        window.showFloating(options)
        return name
    }

    func window(_ gizmoID: String, _ name: String) -> WebGizmoInstance? {
        transient.values.first { $0.gizmo.id == gizmoID && $0.windowName == name }
    }

    func windows(openedBy opener: WebGizmoInstance) -> [WebGizmoInstance] {
        transient.values.filter { $0.windowName != nil && $0.opener === opener }
    }

    /// The page a message to a gizmo goes to: an edge or background gizmo's, or a ring press still open.
    func mainPage(_ gizmoID: String) -> WebGizmoInstance? {
        live[gizmoID] ?? transient.values.first { $0.gizmo.id == gizmoID && $0.windowName == nil && $0.mode == .run }
    }

    func keep(_ instance: WebGizmoInstance) {
        transient[ObjectIdentifier(instance)] = instance
        instance.onClose = { [weak self, weak instance] in
            guard let instance else { return }
            self?.transient[ObjectIdentifier(instance)] = nil
        }
    }

    // MARK: - localStorage, one per gizmo

    func storage(_ gizmo: WebGizmo) -> [String: String] {
        if let cached = storages[gizmo.id] { return cached }
        let loaded = (try? Data(contentsOf: gizmo.storage)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        storages[gizmo.id] = loaded
        return loaded
    }

    func saveStorage(_ gizmo: WebGizmo, _ values: [String: String]) {
        storages[gizmo.id] = values
        try? FileManager.default.createDirectory(at: gizmo.storage.deletingLastPathComponent(), withIntermediateDirectories: false) // a deleted gizmo stays deleted
        try? JSONEncoder().encode(values).write(to: gizmo.storage, options: .atomic)
    }

    /// An event every page that asked for it hears (`gizmate.on(event)`).
    func broadcast(_ event: String, _ payload: [String: Any]) {
        for instance in allInstances where instance.events.contains(event) { instance.emit(event, payload) }
    }

    // MARK: - Clipboard events

    func subscriptionsChanged() {
        let anyone = (Array(live.values) + Array(transient.values)).contains { $0.hearsClipboard }
        anyone ? clipboard.start() : clipboard.stop()
    }

    private func clipboardChanged(_ change: ClipboardChange) {
        var event: [String: Any] = [:]
        if let text = change.text { event["text"] = text }
        if let png = change.image {
            let url = FileManager.default.temporaryDirectory.appending(path: "gizmate-copy-\(UUID().uuidString).png")
            if (try? png.write(to: url)) != nil { event["image"] = url.path }
        }
        if let file = change.file { event["file"] = file.path }
        guard !event.isEmpty else { return }
        for instance in Array(live.values) + Array(transient.values) where instance.hearsClipboard {
            instance.emit("clipboard", event)
        }
    }

    // MARK: - Files

    private func reload(_ id: String, launching: Bool = false) {
        // A save reloads the main page, and its second windows would keep the old code: they go, and it opens them again.
        transient.values.filter { $0.gizmo.id == id && $0.windowName != nil }.forEach { $0.close() }
        // So does a preview still settling, whatever this save turns out to be (broken, now a resident,
        // a newer preview): its older picture must not land last.
        transient.values.filter { $0.gizmo.id == id && $0.mode == .preview }.forEach { $0.dispose() }
        let folder = root.appending(path: id, directoryHint: .isDirectory)
        let gizmo: WebGizmo
        do {
            guard FileManager.default.fileExists(atPath: folder.path) else { throw WebGizmo.Problem("deleted") }
            gizmo = try WebGizmo.load(id: id, folder: folder)
        } catch {
            gizmos[id] = nil
            live.removeValue(forKey: id)?.close()
            if FileManager.default.fileExists(atPath: folder.path) {
                WebGizmoInstance.writeLog(folder.appending(path: ".gizmate/log.txt"), fresh: true,
                                          "Not loaded: \(error.localizedDescription)")
            }
            rebuildDocks(); return
        }
        gizmos[id] = gizmo
        if !runs(gizmo) { live.removeValue(forKey: id)?.close() }
        options[id] = (try? Data(contentsOf: gizmo.optionsFile)).flatMap { try? JSONDecoder().decode([WebGizmo.Option].self, from: $0) }
        let places = WebGizmo.Place.allCases.filter(gizmo.places.contains).map(\.rawValue).joined(separator: ", ")
        // A launch that keeps the last preview keeps its log too: its errors are still the gizmo's.
        let keepsPreview = launching && !resident(gizmo) && Self.previewIsCurrent(gizmo)
        WebGizmoInstance.writeLog(gizmo.log, fresh: !keepsPreview, "Loaded \(gizmo.name) (place: \(places))")
        if ringFanIsFull(for: gizmo) {
            WebGizmoInstance.writeLog(gizmo.log, fresh: false, "Not on the ring: the folder holding \"*\" is full (\(RadialMenuLayoutPolicy.fanCapacity) buttons). Name it in a ring slot or folder in layout.json, or take another off")
        }
        if !resident(gizmo) {
            // A launch finds every gizmo at once. Previewing them all started ~50 web pages
            // (each with its own WebContent process, and real model calls on sample text) to
            // redraw pictures that had not changed. A save still previews.
            if keepsPreview {
                WebGizmoInstance.writeLog(gizmo.log, fresh: false, "Preview not rerun at launch: the last preview is newer than every file")
                return rebuildDocks()
            }
            let preview = WebGizmoInstance(gizmo: gizmo, mode: .preview, storage: storage(gizmo))
            preview.selection = Self.testInputs(gizmo)["selection"] as? String ?? WebGizmoAssets.sampleSelection
            keep(preview)
            preview.park()
            preview.load()
        } else if !runs(gizmo) {
            WebGizmoInstance.writeLog(gizmo.log, fresh: false, "Off: layout.json's off names it, so it does not run")
        } else {
            let instance = live[id] ?? WebGizmoInstance(gizmo: gizmo, mode: .live, storage: storage(gizmo))
            let wasOnDesktop = instance.gizmo.onDesktop && live[id] != nil
            instance.gizmo = gizmo
            live[id] = instance
            if gizmo.onDesktop {
                instance.load()
                instance.showFloating([:])
            } else {
                if wasOnDesktop { instance.hideFloating() }
                // Visible while it loads, so a page that works only when seen draws its picture.
                instance.park()
                instance.load()
            }
        }
        rebuildDocks()
    }

    /// A resident runs, unless the layout took it off and no edge still shows it:
    /// then it has nowhere to be seen, and its page would only spend.
    func runs(_ gizmo: WebGizmo) -> Bool {
        resident(gizmo) && (!layout.off.contains(gizmo.id) || layout.namesOnAnEdge(gizmo.id))
    }

    /// Whether the gizmo keeps a page alive: its own place is an edge, the background or the desktop, or the layout
    /// put it on an edge. A ring gizmo moved to an edge used to get no page, so its tab never came.
    func resident(_ gizmo: WebGizmo) -> Bool {
        gizmo.resident || layout.namesOnAnEdge(gizmo.id)
    }

    static func testInputs(_ gizmo: WebGizmo) -> [String: Any] {
        (try? Data(contentsOf: gizmo.folder.appending(path: "test.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    private func loadLayout() {
        let file = root.appending(path: "layout.json")
        guard let data = try? Data(contentsOf: file) else { layout = WebGizmoLayout(); return }
        do { layout = try JSONDecoder().decode(WebGizmoLayout.self, from: data) } catch {
            layout = WebGizmoLayout()
            WebGizmoInstance.writeLog(root.appending(path: ".gizmate/layout-error.txt"), fresh: true, "layout.json: \(error)")
        }
    }

    /// Writes `layout.json`; the folder watch applies it, as it does an agent's edit.
    func updateLayout(_ next: WebGizmoLayout) {
        layout = next
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try? encoder.encode(next).write(to: root.appending(path: "layout.json"), options: .atomic)
        rebuildDocks()
        // Not left to the folder watch: an atomic write can reach it under the temporary file's name.
        residentsToggled().forEach { reload($0) }
    }

    /// Residents the layout put in or took out of off since they last loaded: they start or stop.
    private func residentsToggled() -> [String] {
        gizmos.values.filter { runs($0) != (live[$0.id] != nil) }.map(\.id)
    }

    /// A desktop window moved, or the person changed Keep on Top: remembered in layout.json,
    /// written once the drag has stopped for a moment.
    func setDesktopSpot(_ key: String, frame: [String: Any], onTop: Bool? = nil) {
        func number(_ name: String) -> Double { (frame[name] as? NSNumber)?.doubleValue ?? 0 }
        var next = layout
        let spot = WebGizmoLayout.DesktopSpot(x: number("x").rounded(), y: number("y").rounded(),
                                               width: number("width").rounded(), height: number("height").rounded(),
                                               onTop: onTop ?? layout.desktop[key]?.onTop)
        guard next.desktop[key] != spot else { return }
        next.desktop[key] = spot
        layout = next
        spotWrite?.cancel()
        let write = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // Set again: the echo of an earlier write may have reloaded an older layout meanwhile.
            self.layout.desktop[key] = spot
            self.updateLayout(self.layout)
            self.allInstances.forEach { $0.applyDesktopSpot() }
        }
        spotWrite = write
        DispatchQueue.main.asyncAfter(deadline: .now() + (onTop == nil ? 0.5 : 0), execute: write)
    }

    /// Reloads inside `body` rebuild the docks once at the end, not once each: every rebuild
    /// also syncs Finder's Quick Actions, and a launch reloads a hundred gizmos.
    private func batched(_ body: () -> Void) {
        batching = true
        body()
        batching = false
        rebuildDocks()
    }
    private var batching = false

    static func previewIsCurrent(_ gizmo: WebGizmo) -> Bool {
        let manager = FileManager.default
        let state = gizmo.folder.appending(path: ".gizmate")
        guard manager.fileExists(atPath: state.appending(path: "preview.png").path),
              let shot = (try? manager.attributesOfItem(atPath: state.appending(path: "preview-rendered").path))?[.modificationDate] as? Date
        else { return false }
        let files = manager.enumerator(at: gizmo.folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])
        while let url = files?.nextObject() as? URL {
            if url.lastPathComponent == "node_modules" { files?.skipDescendants(); continue }
            if let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date > shot { return false }
        }
        return true
    }

    private func rebuildDocks() {
        guard !batching else { return }
        revision += 1
        FinderActions.sync(gizmos.values.filter { !layout.off.contains($0.id) })
        app?.dockControllers.forEach { $0.rebuild() }
    }

    private func watch() {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info else { return }
            let me = Unmanaged<WebGizmos>.fromOpaque(info).takeUnretainedValue()
            let changed = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
            MainActor.assumeIsolated { me.filesChanged(changed) }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(nil, callback, &context, [root.path] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.15, flags) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private func filesChanged(_ paths: [String]) {
        let prefix = root.resolvingSymlinksInPath().path + "/"
        for path in paths {
            let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            guard resolved.hasPrefix(prefix) else { continue }
            let parts = resolved.dropFirst(prefix.count).split(separator: "/").map(String.init)
            guard let id = parts.first, !id.hasPrefix(".") else { continue }
            if id == "layout.json" {
                loadLayout(); rebuildDocks()
                allInstances.forEach { $0.applyDesktopSpot() }
                // A gizmo put in or taken out of off starts or stops.
                pending.formUnion(residentsToggled())
                continue
            }
            if id == "settings.json" { SettingsFile.shared.fileChanged(); continue }
            // README.md, AGENTS.md, CLAUDE.md and the like sit beside the gizmos, not in one.
            if id.contains(".") { continue }
            // Our own log, storage and preview must not reload the gizmo that wrote them.
            if parts.count > 1, parts[1] == ".gizmate" { continue }
            pending.insert(id)
        }
        guard !pending.isEmpty else { return }
        settle?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let ids = self.pending
            self.pending = []
            self.batched { ids.forEach { self.reload($0) } }
        }
        settle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }
}
