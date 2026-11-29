import AppKit
import CoreServices

/// PROTOTYPE (2026-11-29): a gizmo is a folder of ordinary web code an agent
/// writes, not a manifest Gizmate interprets. `~/Gizmos/<id>/gizmo.json`
/// says where it lives; `index.html` is the whole tool, and `window.gizmate`
/// (WebGizmoBridge) is the Mac. Saving a file reloads it. Nothing here touches
/// the V2 package store, the workspace or DockStore, so deleting `Web/` and
/// the three call sites that name `WebGizmos` removes the prototype.
struct WebGizmo: Equatable {
    enum Place: String { case ring, left, right, top, background }

    let id: String
    let folder: URL
    let name: String
    let icon: RingIconKind
    let place: Place
    /// Ring only: false runs the page hidden, for a tool that only acts.
    let window: Bool
    let size: NSSize

    var edge: DockEdge? { DockEdge(rawValue: place.rawValue) }
    var log: URL { folder.appending(path: ".gizmate/log.txt") }
    var storage: URL { folder.appending(path: ".gizmate/storage.json") }

    private struct Manifest: Decodable {
        var name: String
        var icon: String?
        var place: String
        var window: Bool?
        var size: [Double]?
    }

    static func load(id: String, folder: URL) throws -> WebGizmo {
        let file = folder.appending(path: "gizmo.json")
        guard let data = try? Data(contentsOf: file) else { throw Problem("gizmo.json is missing") }
        let raw: Manifest
        do { raw = try JSONDecoder().decode(Manifest.self, from: data) } catch { throw Problem("gizmo.json: \(error)") }
        guard let place = Place(rawValue: raw.place) else {
            throw Problem("gizmo.json: place must be one of ring, left, right, top, background (got \"\(raw.place)\")")
        }
        guard FileManager.default.fileExists(atPath: folder.appending(path: "index.html").path) else { throw Problem("index.html is missing") }
        let icon: RingIconKind
        if let name = raw.icon, ["svg", "png"].contains((name as NSString).pathExtension.lowercased()),
           FileManager.default.fileExists(atPath: folder.appending(path: name).path) {
            icon = .file(folder.appending(path: name))
        } else if let name = raw.icon, NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil {
            icon = .symbol(name)
        } else {
            icon = .symbol("sparkles")
        }
        let defaultSize: NSSize = place == .top ? NSSize(width: 640, height: 320) : NSSize(width: 360, height: place == .ring ? 280 : 560)
        let size = raw.size.flatMap { $0.count == 2 ? NSSize(width: max(160, $0[0]), height: max(80, $0[1])) : nil } ?? defaultSize
        return WebGizmo(id: id, folder: folder, name: raw.name, icon: icon, place: place, window: raw.window ?? true, size: size)
    }

    struct Problem: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }
}

@MainActor
final class WebGizmos {
    static let shared = WebGizmos()

    let root = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Gizmos", directoryHint: .isDirectory)
    weak var app: GizmateApp?
    private(set) var gizmos: [String: WebGizmo] = [:]
    /// Edge and background gizmos: one page each, alive while the app runs.
    private var live: [String: WebGizmoInstance] = [:]
    /// Ring presses still open, and the preview a save of a ring gizmo renders.
    private var transient: [ObjectIdentifier: WebGizmoInstance] = [:]
    private var stream: FSEventStreamRef?
    private var pending: Set<String> = []
    private var settle: DispatchWorkItem?
    private var storages: [String: [String: String]] = [:]
    private let clipboard = ClipboardWatcher()

    func start(app: GizmateApp) {
        self.app = app
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? WebGizmoAssets.readme.write(to: root.appending(path: "README.md"), atomically: true, encoding: .utf8)
        clipboard.onChange = { [weak self] change in self?.clipboardChanged(change) }
        watch()
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        ids.filter { !$0.hasPrefix(".") }.forEach(reload)
    }

    // MARK: - Where they live

    func dockItems(on edge: DockEdge) -> [DockItem] {
        gizmos.values.filter { $0.edge == edge }.sorted { $0.name < $1.name }.compactMap { gizmo in
            guard let instance = live[gizmo.id] else { return nil }
            return DockItem(id: "web.\(gizmo.id)", title: gizmo.name, icon: gizmo.icon) { instance.viewForDock() }
        }
    }

    var ringGizmos: [WebGizmo] {
        gizmos.values.filter { $0.place == .ring }.sorted { $0.name < $1.name }
    }

    // MARK: - Running

    /// A ring press. The selection is read before anything of ours is on
    /// screen, so the read goes to the app the person was in.
    func press(_ gizmo: WebGizmo, armedText: String) {
        guard let app else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let source = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        let armed = armedText.isEmpty ? (app.translateButtonController?.selectedText ?? "") : armedText
        Task { @MainActor in
            let selection = armed.isEmpty ? await self.readSelectionNow() : armed
            let instance = WebGizmoInstance(gizmo: gizmo, mode: .run, storage: self.storage(gizmo))
            instance.selection = selection
            instance.source = source
            self.keep(instance)
            instance.load()
            if gizmo.window { instance.showPanel(near: NSEvent.mouseLocation) } else { instance.park() }
        }
    }

    func readSelectionNow() async -> String {
        guard let app, app.accessibilityIsTrusted() else { return "" }
        try? await Task.sleep(nanoseconds: 50_000_000)
        let context: SelectedTextContext? = await withCheckedContinuation { continuation in
            app.selectionReader.readSelectedTextContext(allowClipboardFallback: true) { continuation.resume(returning: $0) }
        }
        return context?.text ?? ""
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
        try? FileManager.default.createDirectory(at: gizmo.storage.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(values).write(to: gizmo.storage, options: .atomic)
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

    private func reload(_ id: String) {
        let folder = root.appending(path: id, directoryHint: .isDirectory)
        let old = gizmos[id]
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
        if gizmo.place == .ring || gizmo.place != old?.place { live.removeValue(forKey: id)?.close() }
        WebGizmoInstance.writeLog(gizmo.log, fresh: true, "Loaded \(gizmo.name) (place: \(gizmo.place.rawValue))")
        if gizmo.place == .ring {
            let preview = WebGizmoInstance(gizmo: gizmo, mode: .preview, storage: storage(gizmo))
            preview.selection = Self.testInputs(gizmo)["selection"] as? String ?? WebGizmoAssets.sampleSelection
            keep(preview)
            preview.park()
            preview.load()
        } else {
            let instance = live[id] ?? WebGizmoInstance(gizmo: gizmo, mode: .live, storage: storage(gizmo))
            instance.gizmo = gizmo
            live[id] = instance
            instance.load()
        }
        rebuildDocks()
    }

    static func testInputs(_ gizmo: WebGizmo) -> [String: Any] {
        (try? Data(contentsOf: gizmo.folder.appending(path: "test.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    private func rebuildDocks() {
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
            guard let id = parts.first, !id.hasPrefix("."), id != "README.md" else { continue }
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
            ids.forEach(self.reload)
        }
        settle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }
}
