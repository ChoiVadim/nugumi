import AVFoundation
import AppKit
import ScreenCaptureKit
import UniformTypeIdentifiers
import Vision
import WebKit

/// `window.gizmate`: what a web gizmo can ask of the Mac. Each method is a
/// primitive the app already had (the selection reader, the capture overlay,
/// the capsule, the model slots); composing them is the page's job, in
/// JavaScript, which is the thing an agent already writes well.
@MainActor
final class WebGizmoBridge: NSObject, WKScriptMessageHandlerWithReply {
    private weak var instance: WebGizmoInstance?

    init(instance: WebGizmoInstance) {
        self.instance = instance
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                                           replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        MainActor.assumeIsolated {
            guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.isFileURL == true,
                  let body = message.body as? [String: Any], let method = body["m"] as? String
            else { return replyHandler(nil, "gizmate is only available to the gizmo's own page") }
            let args = body["a"] as? [String: Any] ?? [:]
            Task { @MainActor in
                let started = Date()
                // ask, dictate and screenshot wait on the person; a preview's snapshot need not.
                let counted = !["ask", "dictate", "screenshot"].contains(method)
                if counted { self.instance?.pendingCalls += 1 }
                defer { if counted { self.instance?.pendingCalls -= 1 } }
                do {
                    let result = try await self.call(method, args)
                    // What the person had (a copied password, a file) stays out of a plain-text log.
                    let shown = Self.private.contains(method) ? Self.shape(result) : Self.brief(self.instance?.redacted(result))
                    self.instance?.log("\(method)(\(Self.brief(self.instance?.redacted(args)))) → \(shown) [\(Int(Date().timeIntervalSince(started) * 1000)) ms]")
                    replyHandler(result ?? NSNull(), nil)
                } catch {
                    let text = (error as? LocalizedError)?.errorDescription
                        ?? (error as? CustomStringConvertible).map(\.description) ?? error.localizedDescription
                    // The page gets the rejection; "error:" is kept for what it then leaves unhandled.
                    self.instance?.log("rejected: \(method)(\(Self.brief(self.instance?.redacted(args)))): \(text)")
                    replyHandler(nil, text)
                }
            }
        }
    }

    private func call(_ method: String, _ a: [String: Any]) async throws -> Any? {
        guard let instance, let app = WebGizmos.shared.app else { throw WebGizmo.Problem("Gizmate is shutting down") }
        let preview = instance.mode == .preview
        let test = preview ? WebGizmos.testInputs(instance.gizmo) : [:]
        func string(_ key: String) -> String { a[key] as? String ?? "" }
        /// In a preview nothing reaches the person's apps; the log says what would have.
        func acts(_ what: String) -> Bool {
            if preview { instance.log("[preview] not performed: \(what)") }
            return !preview
        }
        func interactive<T>(_ body: () async throws -> T) async rethrows -> T {
            instance.interacting += 1
            defer { instance.interacting -= 1 }
            return try await body()
        }

        if let (component, name) = WebComponentRegistry.component(for: method) {
            return try await component.call(WebGizmoCall(name: name, args: a, instance: instance, app: app))
        }
        if method.hasPrefix("notes."), let result = try notesCall(method, a, store: app.notesStore, preview: preview) {
            if preview, result as? String == "preview" { instance.log("[preview] not performed: \(method)") }
            return result
        }
        switch method {
        case "selection":
            if instance.mode != .live { return instance.selection }
            return await WebGizmos.shared.readSelectionNow()

        case "finderSelection":
            if preview { return test["files"] ?? [] }
            if !instance.files.isEmpty { return instance.files }
            // {clipboard: false}: only what Finder has selected, so "nothing selected" is an empty list.
            if a["clipboard"] as? Bool == false { return FinderSelection.current().map(\.path) }
            return ToolContext.readFiles().map(\.path)

        case "finderRecentFolders":
            // Finder's Go › Recent Folders, as bookmarks in its preferences.
            let recents = CFPreferencesCopyAppValue("FXRecentFolders" as CFString, "com.apple.finder" as CFString) as? [[String: Any]] ?? []
            return recents.compactMap { item -> [String: Any]? in
                var stale = false
                guard let bookmark = item["file-bookmark"] as? Data,
                      let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale) else { return nil }
                return ["name": item["name"] as? String ?? url.lastPathComponent, "path": url.path]
            }

        case "finderFolder":
            if preview { return test["folder"] ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").path }
            return FinderSelection.folder() ?? NSNull()

        case "frontApp":
            guard let app = Self.frontApp(instance) else { return NSNull() }
            return ["name": app.localizedName ?? "", "bundleID": app.bundleIdentifier ?? "", "pid": Int(app.processIdentifier)]

        case "clipboard.read":
            if preview { return ["text": test["clipboard"] as? String ?? WebGizmoAssets.sampleSelection] }
            let board = NSPasteboard.general
            var out: [String: Any] = [:]
            if let text = ClipboardWatcher.text(of: board) { out["text"] = text }
            if let png = ClipboardWatcher.png(board) { out["image"] = try Self.temporary(png, ext: "png") }
            if let file = ClipboardWatcher.file(of: board) { out["file"] = file.path }
            let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            if files.count > 1 { out["files"] = files.map(\.path) }
            return out

        case "clipboard.write":
            guard acts("clipboard.write") else { return true }
            let board = NSPasteboard.general
            if let file = a["file"] {
                // A file itself, as Finder's Copy makes it: pastes as the file (an animated GIF stays animated).
                let urls = ((file as? [String]) ?? [file as? String ?? ""]).map { Self.url($0, in: instance.gizmo) as NSURL }
                board.clearContents()
                board.writeObjects(urls)
            } else if let image = a["image"] as? String {
                let data = try Self.bytes(image)
                guard let bitmap = NSBitmapImageRep(data: data), let png = bitmap.representation(using: .png, properties: [:]) else {
                    throw WebGizmo.Problem("clipboard.write: \(image.prefix(80)) is not an image")
                }
                board.clearContents()
                board.setData(png, forType: .png)
                board.setData(bitmap.tiffRepresentation, forType: .tiff)
            } else {
                board.clearContents()
                board.setString(string("text"), forType: .string)
            }
            return true

        case "paste":
            let text = string("text")
            let image = a["image"] as? String
            guard acts(image == nil ? "paste \(text.count) characters into the front app" : "paste a picture into the front app") else { return true }
            let front = NSWorkspace.shared.frontmostApplication
            guard let target = instance.source?.processIdentifier
                    ?? (front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front?.processIdentifier)
            else { throw WebGizmo.Problem("paste: no application to paste into") }
            instance.hidePanel()
            app.lastReplacementSourcePID = target
            if let image {
                guard let bitmap = NSBitmapImageRep(data: try Self.bytes(image)), let png = bitmap.representation(using: .png, properties: [:]),
                      let tiff = bitmap.tiffRepresentation else { throw WebGizmo.Problem("paste: \(image) is not a picture") }
                app.replaceCurrentSelection(with: [(png, .png), (tiff, .tiff)])
            } else {
                app.replaceCurrentSelection(with: [(Data(text.utf8), .string)])
            }
            return true

        case "transcribe":
            let url = Self.url(string("path"), in: instance.gizmo)
            guard FileManager.default.fileExists(atPath: url.path) else { throw WebGizmo.Problem("transcribe: no file at \(url.path)") }
            return try await WebTranscription.transcribe(url, language: a["language"] as? String, timestamps: a["timestamps"] as? Bool ?? false)

        case "type":
            // Key by key, each carrying its own character, so the layout in use does not matter.
            let text = string("text")
            guard acts("type \(text.count) characters into the front app") else { return true }
            guard text.count + (a["backspaces"] as? Int ?? 0) > 0 else { return true }
            try await Keyboard.bringForward(instance)
            for _ in 0..<max(a["backspaces"] as? Int ?? 0, 0) {
                Keyboard.key(51)
                try await Task.sleep(for: .milliseconds(4))
            }
            for character in text {
                switch character {
                case "\n", "\r\n", "\r": Keyboard.key(36)
                case "\t": Keyboard.key(48)
                default: Keyboard.key(0, characters: Array(String(character).utf16))
                }
                try await Task.sleep(for: .milliseconds(4))
            }
            return true

        case "screenshot":
            let mode = a["mode"] as? String ?? "area"
            if preview {
                let picture: Any = (test["screenshot"] as? String).map { Self.url($0, in: instance.gizmo).path } ?? NSNull()
                return ["path": picture, "text": test["screenshotText"] ?? "", "preview": true]
            }
            do {
            return try await interactive { () async throws -> Any in
                switch mode {
                case "area", "text":
                    // ponytail: the rect is read off the drag screencapture -i saw, and kept only when its size
                    // matches the picture's; a window picked with Space has no drag and gets no rect.
                    var down: NSPoint?, up: NSPoint?
                    let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
                        if event.type == .leftMouseDown { down = NSEvent.mouseLocation } else { up = NSEvent.mouseLocation }
                    }
                    defer { monitor.map(NSEvent.removeMonitor) }
                    let shot = try await app.captureToolScreenshot(readingText: mode == "text")
                    var out: [String: Any] = ["path": shot.imageURL.path, "text": shot.text]
                    if let down, let up, let rep = NSImageRep(contentsOf: shot.imageURL) {
                        let rect = NSRect(x: min(down.x, up.x), y: min(down.y, up.y), width: abs(up.x - down.x), height: abs(up.y - down.y))
                        let scale = NSScreen.screens.first { $0.frame.contains(down) }?.backingScaleFactor ?? 2
                        if abs(rect.width * scale - CGFloat(rep.pixelsWide)) <= 2 * scale, abs(rect.height * scale - CGFloat(rep.pixelsHigh)) <= 2 * scale {
                            let flipped = WindowsComponent.flipped(rect)
                            out["rect"] = ["x": flipped.minX, "y": flipped.minY, "width": flipped.width, "height": flipped.height]
                        }
                    }
                    return out
                case "window":
                    let window: WindowsComponent.Window
                    if let id = a["id"] as? Int {
                        guard let found = WindowsComponent.allWindows().first(where: { $0.id == CGWindowID(id) }) else {
                            throw WebGizmo.Problem("screenshot: no window \(id); take ids from windows.list()")
                        }
                        window = found
                    } else {
                        guard let front = WindowsComponent.frontWindow(instance) else { throw WebGizmo.Problem("screenshot: no window in front") }
                        window = front
                    }
                    let path = try await Self.captureWindow(window.id)
                    return ["path": path, "id": Int(window.id),
                            "rect": ["x": window.frame.minX, "y": window.frame.minY, "width": window.frame.width, "height": window.frame.height]]
                case "screen":
                    let capture = try await app.captureWholeScreen()
                    // Remembered so annotate can draw over the screen this picture came from.
                    app.gizmoCaptureProvenance.remember(image: capture.image.data, screenFrame: capture.screenFrame)
                    return ["path": try GizmateApp.writeCaptureFile(capture, prefix: "screen").imageURL.path]
                case "draw", "drawArea":
                    guard let capture = try await app.captureDrawnScreen(areaFirst: mode == "drawArea") else { return NSNull() }
                    app.gizmoCaptureProvenance.remember(image: capture.image.data, screenFrame: capture.screenFrame)
                    return ["path": try GizmateApp.writeCaptureFile(capture, prefix: "drawn").imageURL.path]
                default:
                    throw WebGizmo.Problem("screenshot: mode is area, text, screen, window, draw or drawArea")
                }
            }
            } catch where ScreenshotTranslationError.isCancellation(error) || error is CancellationError {
                return NSNull() // the person pressed Esc
            }

        case "ask":
            if preview { return test["ask"] as? String ?? "sample answer" }
            if let typed = await interactive({ await app.askAtPointer(string("prompt")) }) { return typed }
            return NSNull()

        case "confirm":
            // Before what cannot be undone: macOS's own alert, its button red when the action destroys something.
            // A test render never confirms, so nothing is deleted there.
            if preview { return test["confirm"] as? Bool ?? false }
            let alert = NSAlert()
            alert.messageText = string("title").isEmpty ? "Are you sure?" : string("title")
            alert.informativeText = string("text")
            alert.alertStyle = .warning
            let go = alert.addButton(withTitle: string("button").isEmpty ? "OK" : string("button"))
            go.hasDestructiveAction = a["destructive"] as? Bool == true
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            return await interactive({ await alert.run() == .alertFirstButtonReturn })

        case "dictate":
            if string("into") == "app" {
                // Typing mode: phrases go into the app with the caret as they are heard; a second call stops.
                guard acts("toggle dictation into the front app") else { return true }
                app.toggleDictation()
                return true
            }
            if preview { return test["dictate"] as? String ?? "sample dictation" }
            if let heard = await interactive({ await app.dictateToolInput() }) { return heard }
            return NSNull()

        case "llm":
            let scope: ModelUseScope = ["standard": .standard, "deep": .deep][string("model")] ?? .fast
            let images = try (a["images"] as? [String] ?? []).map(Self.visionImage)
            let modelID = app.modelID(for: scope)
            let stream = a["stream"] as? String
            return try await LLMBackendFactory.backend(for: modelID).complete(
                systemPrompt: string("system"), userPrompt: string("prompt"), images: images,
                thinkingLevel: app.thinkingLevel(for: scope), onPartial: { [weak instance] text in
                    guard let stream else { return }
                    Task { @MainActor in instance?.emit(stream, ["text": text]) }
                })

        case "notify":
            guard acts("notify \"\(string("title"))\"") else { return true }
            if app.isRunningFromAppBundle {
                GizmateApp.postGizmoNotification(title: string("title"), body: string("body"),
                                                 click: (a["click"] as? String).map { (instance.gizmo.id, $0) })
            } else {
                // ponytail: `swift run` has no bundle for UNUserNotificationCenter; osascript shows it instead.
                _ = await Self.exec("osascript -e 'on run argv' -e 'display notification (item 2 of argv) with title (item 1 of argv)' -e 'end run' \"$1\" \"$2\"",
                                    args: [string("title"), string("body")], cwd: instance.gizmo.folder, stdin: nil, timeout: 10)
            }
            return true

        case "speak":
            let chosen = (a["voice"] as? String).map { (name: $0, voice: SpeechOut.installedVoice($0)) }
            if let chosen, chosen.voice == nil { throw WebGizmo.Problem("speak: no voice \(chosen.name) is installed. gizmate.voices() lists them") }
            if let file = a["file"] as? String {
                let url = Self.url(file, in: instance.gizmo)
                guard acts("write speech to \(url.path)") else { return url.path }
                // `say` writes the same voices to a file: AAC for .m4a, WAVE for .wav, AIFF otherwise.
                var arguments = ["-o", url.path, "-f", "-"]
                if let voice = chosen?.voice?.name { arguments += ["-v", voice] }
                if let words = ["slow": 140, "fast": 230][string("rate")] { arguments += ["-r", "\(words)"] }
                switch url.pathExtension.lowercased() {
                case "m4a": arguments += ["--file-format=m4af", "--data-format=aac"]
                case "wav": arguments += ["--file-format=WAVE", "--data-format=LEI16"]
                default: break
                }
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let text = string("text")
                let status = try await Task.detached { () throws -> Int32 in
                    let process = Process(), input = Pipe()
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                    process.arguments = arguments
                    process.standardInput = input
                    try process.run()
                    input.fileHandleForWriting.write(Data(text.utf8))
                    try? input.fileHandleForWriting.close()
                    process.waitUntilExit()
                    return process.terminationStatus
                }.value
                guard status == 0 else { throw WebGizmo.Problem("speak: could not write \(url.lastPathComponent)") }
                return url.path
            }
            guard acts("speak \(string("text").count) characters") else { return true }
            if let voice = chosen?.voice {
                SpeechOut.speak(string("text"), rate: GizmoSpeechRate.words[string("rate")] ?? .normal, voice: voice)
                return true
            }
            let receipt = SpeechOut.speak(string("text"), rate: GizmoSpeechRate.words[string("rate")] ?? .normal,
                                          language: a["language"] as? String)
            if let reason = receipt?.notRead { throw WebGizmo.Problem(reason) }
            return true

        case "voices":
            let qualities = [1: "default", 2: "enhanced", 3: "premium"]
            return AVSpeechSynthesisVoice.speechVoices()
                .sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }
                .map { ["id": $0.identifier, "name": $0.name, "language": $0.language, "quality": qualities[$0.quality.rawValue] ?? "default"] }

        case "open":
            let target = string("target")
            guard acts("open \(target)") else { return true }
            // Another gizmo, without a round trip through Launch Services (which a debug build is not registered with).
            if target.hasPrefix("gizmate://"), let url = URL(string: target) { return WebGizmos.shared.openURL(url) }
            let url = target.contains("://") || target.hasPrefix("mailto:") ? URL(string: target) : Self.url(target, in: instance.gizmo)
            guard let url else { throw WebGizmo.Problem("open: \(target) is not a URL or a path") }
            if let args = a["args"] as? [Any] {
                // Launch arguments reach only a starting app, so this is `open -na`: the target, unless it is
                // the app, goes last, as Chrome takes a URL (and hands both to the window already running).
                let app = a["app"] as? String
                guard let appURL = app.map({ $0.hasSuffix(".app") ? Self.url($0, in: instance.gizmo) : NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) })
                        ?? (url.pathExtension == "app" ? url : nil) else {
                    throw WebGizmo.Problem("open: args needs app, or an .app to open")
                }
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.createsNewApplicationInstance = true
                configuration.arguments = args.map { "\($0)" } + (url == appURL ? [] : [url.isFileURL ? url.path : url.absoluteString])
                _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
                return true
            }
            if let app = a["app"] as? String {
                // With a chosen app: a bundle ID or a path to an .app.
                guard let appURL = app.hasSuffix(".app") ? Self.url(app, in: instance.gizmo) : NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else {
                    throw WebGizmo.Problem("open: no app \(app) on this Mac")
                }
                _ = try await NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
                return true
            }
            return NSWorkspace.shared.open(url)

        case "reveal":
            guard acts("reveal \(string("path"))") else { return true }
            NSWorkspace.shared.activateFileViewerSelecting([Self.url(string("path"), in: instance.gizmo)])
            return true

        case "exec":
            // readOnly is the page's word that the command changes nothing, so a preview may show real readings.
            guard a["readOnly"] as? Bool == true || acts("exec \(string("command"))") else { return ["code": 0, "stdout": "", "stderr": "", "preview": true] }
            let cwd = (a["cwd"] as? String).map { Self.url($0, in: instance.gizmo) } ?? instance.gizmo.folder
            return await Self.exec(string("command"), args: (a["args"] as? [Any] ?? []).map { "\($0)" }, cwd: cwd,
                                   stdin: a["stdin"] as? String, timeout: a["timeout"] as? Double ?? 120,
                                   env: (a["env"] as? [String: Any] ?? [:]).mapValues { "\($0)" })

        case "fs.read":
            let data = try Data(contentsOf: Self.url(string("path"), in: instance.gizmo))
            if string("encoding") == "base64" { return data.base64EncodedString() }
            return String(decoding: data, as: UTF8.self)

        case "fs.write":
            let url = Self.url(string("path"), in: instance.gizmo)
            guard acts("write \(url.path)") else { return true }
            let data = string("encoding") == "base64" ? Data(base64Encoded: string("data")) ?? Data() : Data(string("data").utf8)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if a["append"] as? Bool == true, let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile(); handle.write(data); try? handle.close()
            } else {
                try data.write(to: url, options: .atomic)
            }
            return true

        case "fs.stat":
            let url = Self.url(string("path"), in: instance.gizmo), deep = a["deep"] as? Bool == true
            return await Task.detached { () -> Any in
                let keys: [URLResourceKey] = [.isDirectoryKey, .totalFileSizeKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey, .addedToDirectoryDateKey]
                guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return NSNull() }
                var size = values.totalFileSize ?? values.fileSize ?? 0
                if values.isDirectory == true {
                    // A folder's size is everything in it, as Finder's Get Info counts it (a package too), when asked.
                    size = 0
                    if deep { for case let item as URL in FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileSizeKey]) ?? .init() {
                        size += (try? item.resourceValues(forKeys: [.totalFileSizeKey]))?.totalFileSize ?? 0
                    } }
                }
                return ["name": url.lastPathComponent, "path": url.path, "isDirectory": values.isDirectory ?? false, "size": size,
                        "modified": (values.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000,
                        "created": (values.creationDate?.timeIntervalSince1970 ?? 0) * 1000,
                        "added": (values.addedToDirectoryDate ?? values.creationDate).map { $0.timeIntervalSince1970 * 1000 } ?? 0]
            }.value

        case "fs.list":
            let folder = Self.url(string("path"), in: instance.gizmo)
            let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey, .addedToDirectoryDateKey]
            let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                   options: a["hidden"] as? Bool == true ? [] : [.skipsHiddenFiles])
            return urls.map { url -> [String: Any] in
                let values = try? url.resourceValues(forKeys: Set(keys))
                return ["name": url.lastPathComponent, "path": url.path, "isDirectory": values?.isDirectory ?? false,
                        "size": values?.fileSize ?? 0,
                        "modified": (values?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000,
                        "created": (values?.creationDate?.timeIntervalSince1970 ?? 0) * 1000,
                        "added": (values?.addedToDirectoryDate ?? values?.creationDate).map { $0.timeIntervalSince1970 * 1000 } ?? 0]
            }.sorted { ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "") }

        case "close":
            instance.close()
            return true

        case "resize":
            instance.resize(NSSize(width: a["width"] as? Double ?? instance.gizmo.size.width,
                                   height: a["height"] as? Double ?? instance.gizmo.size.height))
            return true

        case "context":
            return app.webGizmoContext(front: Self.frontApp(instance))

        case "readPage":
            guard let front = Self.frontApp(instance) else { throw WebGizmo.Problem("readPage: no app in front") }
            if preview { return ["app": front.localizedName ?? "", "title": "Preview", "url": "https://example.com/preview",
                                 "text": test["page"] as? String ?? WebGizmoAssets.sampleSelection] }
            return try await app.webReadPage(front)

        case "text.clean":
            return TextNormalizer.cleanedTranslation(string("text"))

        case "text.unwrap":
            return TextNormalizer.cleanedSelection(string("text"))

        case "toast":
            // A word at the pointer for a tool with no window: "Copied".
            guard acts("toast \"\(string("text"))\"") else { return true }
            if a["text"] is String { ToastHUD.shared.show(text: string("text"), held: a["held"] as? Bool ?? false) }
            else { ToastHUD.shared.release() } // toast(null) lets a held toast go
            return true

        case "pickFiles":
            if preview { return test["files"] ?? [] }
            let panel = NSOpenPanel()
            panel.canChooseFiles = a["files"] as? Bool ?? true
            panel.canChooseDirectories = a["folders"] as? Bool ?? false
            panel.allowsMultipleSelection = a["multiple"] as? Bool ?? false
            panel.message = a["message"] as? String ?? ""
            if let prompt = a["prompt"] as? String { panel.prompt = prompt }
            if let types = a["types"] as? [String] { panel.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) ?? UTType($0) } }
            NSApp.activate(ignoringOtherApps: true)
            let response = await interactive { await panel.begin() }
            return response == .OK ? panel.urls.map(\.path) : []

        case "dragArm":
            let files = (a["files"] as? [String] ?? []).map { Self.url($0, in: instance.gizmo) }
            instance.webView.armedDrag = (files, a["text"] as? String, (a["image"] as? String).map { Self.url($0, in: instance.gizmo) })
            return true

        case "fs.put":
            let folder = Self.url(string("folder"), in: instance.gizmo)
            guard acts("put \((a["paths"] as? [Any])?.count ?? 0) files into \(folder.path)") else { return [] }
            let urls = (a["paths"] as? [String] ?? []).map { Self.url($0, in: instance.gizmo) }
            return try await Task.detached { try FolderHubDrop.perform(urls, into: folder, optionHeld: a["copy"] as? Bool ?? false).map(\.path) }.value

        case "fs.move":
            let from = Self.url(string("path"), in: instance.gizmo), wanted = Self.url(string("to"), in: instance.gizmo)
            guard acts("move \(from.path) to \(wanted.path)") else { return wanted.path }
            return try await Task.detached { () throws -> String in
                let manager = FileManager.default
                try manager.createDirectory(at: wanted.deletingLastPathComponent(), withIntermediateDirectories: true)
                let to = FolderHubDrop.destination(for: wanted, in: wanted.deletingLastPathComponent()) { manager.fileExists(atPath: $0.path) }
                try manager.moveItem(at: from, to: to)
                return to.path
            }.value

        case "http":
            // The page's fetch is a browser's, from a file:// page (Origin: null, Sec-Fetch-*), and some services
            // answer that with 403. This is the same request from the Mac, as curl sends it.
            guard let target = URL(string: string("url")), ["http", "https"].contains(target.scheme ?? "") else {
                throw WebGizmo.Problem("http: \(string("url")) is not an http(s) URL")
            }
            var request = URLRequest(url: target, timeoutInterval: (a["timeout"] as? NSNumber)?.doubleValue ?? 60)
            request.httpMethod = (a["method"] as? String)?.uppercased() ?? "GET"
            for (key, value) in a["headers"] as? [String: Any] ?? [:] { request.setValue("\(value)", forHTTPHeaderField: key) }
            if let file = a["file"] as? String {
                // A file sent as it is (an upload): straight from disk, never through the page.
                let (data, response) = try await URLSession.shared.upload(for: request, fromFile: Self.url(file, in: instance.gizmo))
                let http = response as? HTTPURLResponse
                let headers = (http?.allHeaderFields ?? [:]).reduce(into: [String: String]()) { $0["\($1.key)".lowercased()] = "\($1.value)" }
                return ["status": http?.statusCode ?? 0, "headers": headers, "text": String(decoding: data, as: UTF8.self)]
            } else if let text = a["body"] as? String {
                request.httpBody = Data(text.utf8)
            } else if let body = a["body"], !(body is NSNull) {
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
                if request.value(forHTTPHeaderField: "Content-Type") == nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            let http = response as? HTTPURLResponse
            let headers = (http?.allHeaderFields ?? [:]).reduce(into: [String: String]()) { $0["\($1.key)".lowercased()] = "\($1.value)" }
            return ["status": http?.statusCode ?? 0, "headers": headers, "text": String(decoding: data, as: UTF8.self)]

        case "fs.download":
            // A finished video or picture a service links to, straight to disk: through fetch it would cross the bridge as base64.
            guard let source = URL(string: string("url")), ["http", "https"].contains(source.scheme ?? "") else {
                throw WebGizmo.Problem("fs.download: \(string("url")) is not an http(s) URL")
            }
            let named = source.lastPathComponent.isEmpty || source.lastPathComponent == "/" ? "download" : source.lastPathComponent
            var wanted = Self.url((a["path"] as? String) ?? ".gizmate/data/\(named)", in: instance.gizmo)
            guard acts("download \(source.absoluteString) to \(wanted.path)") else { return wanted.path }
            var request = URLRequest(url: source, timeoutInterval: 600)
            for (key, value) in a["headers"] as? [String: Any] ?? [:] { request.setValue("\(value)", forHTTPHeaderField: key) }
            let (file, response) = try await URLSession.shared.download(for: request)
            if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
                try? FileManager.default.removeItem(at: file)
                throw WebGizmo.Problem("fs.download: HTTP \(status) from \(source.host ?? "")")
            }
            // A signed link often has no extension, and Quick Look and <video> need one: the Content-Type names it.
            if wanted.pathExtension.isEmpty, let ext = response.mimeType.flatMap({ UTType(mimeType: $0)?.preferredFilenameExtension }) {
                wanted.appendPathExtension(ext)
            }
            return try await Task.detached { [wanted] () throws -> String in
                let manager = FileManager.default
                try manager.createDirectory(at: wanted.deletingLastPathComponent(), withIntermediateDirectories: true)
                let to = FolderHubDrop.destination(for: wanted, in: wanted.deletingLastPathComponent()) { manager.fileExists(atPath: $0.path) }
                try manager.moveItem(at: file, to: to)
                return to.path
            }.value

        case "fs.mkdir":
            let url = Self.url(string("path"), in: instance.gizmo)
            guard acts("make the folder \(url.path)") else { return url.path }
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url.path

        case "fs.temp":
            let url = FileManager.default.temporaryDirectory.appending(path: "gizmate-\(instance.gizmo.id)-\(UUID().uuidString.prefix(8))")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url.path

        case "fs.remove":
            // For good, so only where a gizmo keeps its own things: its folder and the temporary folder.
            let roots = [instance.gizmo.folder, FileManager.default.temporaryDirectory].map { $0.resolvingSymlinksInPath().path + "/" }
            let urls = (a["paths"] as? [String] ?? []).map { Self.url($0, in: instance.gizmo).resolvingSymlinksInPath() }
            for url in urls where !roots.contains(where: { url.path.hasPrefix($0) }) {
                throw WebGizmo.Problem("fs.remove deletes only inside this gizmo's folder or a temporary folder; \(url.path) goes to the Trash with fs.trash")
            }
            guard acts("delete \(urls.count) files for good") else { return true }
            for url in urls where FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return true

        case "fs.trash":
            let urls = (a["paths"] as? [String] ?? []).map { Self.url($0, in: instance.gizmo) }
            guard acts("move \(urls.count) files to the Trash") else { return true }
            _ = try await NSWorkspace.shared.recycle(urls)
            return true

        case "menu":
            // A menu of the page's own, drawn by macOS at the pointer: a right-click menu that looks like one.
            guard !preview else { return NSNull() }
            var chosen: String?
            func build(_ items: [[String: Any]]) -> NSMenu {
                let menu = NSMenu()
                menu.autoenablesItems = false
                for item in items {
                    if item["separator"] as? Bool == true { menu.addItem(.separator()); continue }
                    let title = item["title"] as? String ?? ""
                    if let section = item["section"] as? String {
                        menu.addItem(NSMenuItem.sectionHeader(title: section)); continue
                    }
                    let id = item["id"] as? String ?? title
                    let entry = ActionMenuItem(title, checked: item["checked"] as? Bool == true) { chosen = id }
                    entry.isEnabled = item["enabled"] as? Bool != false
                    if let symbol = item["symbol"] as? String { entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
                    if let sub = item["items"] as? [[String: Any]] { entry.submenu = build(sub) }
                    menu.addItem(entry)
                }
                return menu
            }
            build(a["items"] as? [[String: Any]] ?? []).popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            return chosen ?? NSNull()

        case "fileMenu":
            let urls = (a["paths"] as? [String] ?? []).map { Self.url($0, in: instance.gizmo) }
            guard !preview, !urls.isEmpty else { return false }
            let menu = FileActionMenu(urls: urls, onFilesChanged: { [weak instance] error in
                if let error { instance?.log("error: fileMenu: \(error.localizedDescription)") }
            }, windowLevel: instance.webView.window?.level ?? .normal)
            instance.fileMenu = menu
            defer { instance.fileMenu = nil }
            return menu.makeMenu()?.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) ?? false

        case "watch":
            let id = string("id"), folder = Self.url(string("path"), in: instance.gizmo)
            let watch = instance.folderWatches[id] ?? FolderWatch()
            instance.folderWatches[id] = watch
            watch.start(folder) { [weak instance] in instance?.emit("watch:\(id)", ["path": folder.path]) }
            return true

        case "unwatch":
            instance.folderWatches.removeValue(forKey: string("id"))?.stop()
            return true

        case "symbols":
            return Array(ToolIcons.matching(string("query")).prefix(a["limit"] as? Int ?? 120))

        case "ocr":
            return try await Self.recognizeText(in: Self.url(string("path"), in: instance.gizmo))

        case "bar":
            // Only a ring press's window has the bar; anywhere else the page keeps its own buttons.
            guard instance.mode == .run else { return false }
            instance.barItems = (a["items"] as? [[String: Any]] ?? []).map {
                WindowBarItem(symbol: $0["symbol"] as? String ?? "circle", title: $0["title"] as? String ?? "")
            }
            return true

        case "show":
            // A preview renders off screen; a window of its own would land on the person's screen with no way to close it.
            guard acts("show a window") else { return true }
            if instance.mode == .run, a.isEmpty { instance.showIfHidden(); return true }
            if instance.gizmo.edge == nil || instance.mode == .run || instance.windowName != nil { instance.showFloating(a); return true }
            return WebGizmos.shared.show(instance.gizmo)

        case "openWindow":
            let name = a["name"] as? String ?? string("page").split(separator: "?").first.map(String.init) ?? "window"
            guard acts("open the window \(name)") else { return name }
            return try WebGizmos.shared.openWindow(from: instance, name: name, page: string("page"), options: a)

        case "closeWindow":
            WebGizmos.shared.window(instance.gizmo.id, string("name"))?.close()
            return true

        case "send":
            let to = string("to")
            let target: WebGizmoInstance?
            if to == "main" {
                target = instance.opener ?? WebGizmos.shared.mainPage(instance.gizmo.id)
            } else if let window = WebGizmos.shared.window(instance.gizmo.id, to) {
                target = window
            } else {
                target = WebGizmos.shared.mainPage(to)
            }
            guard let target, target !== instance else {
                throw WebGizmo.Problem("send: nothing is running as \(to); it takes 'main', a window's name or the id of an edge or background gizmo")
            }
            let from: [String: Any] = ["gizmo": instance.gizmo.id, "window": instance.windowName ?? NSNull() as Any]
            target.emit("message", ["from": from, "data": a["data"] ?? NSNull()])
            return true

        case "frame":
            return instance.frameJSON ?? NSNull()

        case "hide":
            if instance.mode == .run {
                instance.hidePanel()
            } else if instance.windowName == nil, WebGizmos.shared.hide(instance.gizmo) {
                // ponytail: a beat for the window server to take the panel off screen, so a screenshot
                // taken next leaves it out; wait on the window's occlusion state if a beat proves short.
                try? await Task.sleep(for: .milliseconds(120))
            } else {
                instance.hideFloating()
            }
            return true

        case "dragWindow":
            guard let window = instance.webView.window, let down = instance.webView.lastMouseDown else { return false }
            window.performDrag(with: down)
            return true

        case "live.start":
            guard !preview else { return true }
            guard let key = KeychainStore.apiKey(for: .openAI), !key.isEmpty else {
                throw WebGizmo.Problem("Live runs on OpenAI's realtime translation, so it needs an OpenAI API key in Settings › Providers.")
            }
            instance.live?.stop()
            let language = (a["language"] as? String).map(TranslationLanguage.language(id:)) ?? app.targetLanguage
            let session = WebLiveSession(apiKey: key, language: language, source: string("source") == "system" ? .systemAudio : .microphone) {
                [weak instance] event in instance?.emit("live", event)
            }
            instance.live = session
            session.start()
            return true

        case "live.pause": instance.live?.pause(); return true
        case "live.resume": instance.live?.resume(); return true
        case "live.stop": instance.live?.stop(); return true
        case "live.setSource": instance.live?.setSource(string("source") == "system" ? .systemAudio : .microphone); return true
        case "live.setLanguage": instance.live?.setLanguage(TranslationLanguage.language(id: string("language"))); return true

        case "setOptions":
            guard !preview else { return true }
            WebGizmos.shared.setOptions(instance.gizmo, (a["options"] as? [Any] ?? []).compactMap(WebGizmo.Option.init(any:)))
            return true

        case "annotate":
            let marks = a["marks"] as? [[String: Any]] ?? []
            guard !marks.isEmpty else { app.closeGizmoAnnotations(); return true }
            guard acts("annotate the screen with \(marks.count) marks") else { return true }
            guard let frame = app.gizmoCaptureProvenance.screenFrame(for: try Self.bytes(string("screenshot"))) else {
                throw WebGizmo.Problem("annotate: screenshot must be a path gizmate.screenshot('screen'), ('draw') or ('drawArea') returned in this session")
            }
            let shapes = try JSONDecoder().decode([AskGizmateAnnotation].self, from: JSONSerialization.data(withJSONObject: marks))
                .filter(\.isValid)
            guard !shapes.isEmpty else { throw WebGizmo.Problem("annotate: no drawable marks (see README for the shape of a mark)") }
            app.drawGizmoAnnotations(shapes, screenFrame: frame)
            return shapes.count

        case "markup":
            if preview { return NSNull() }
            let url = Self.url(string("path"), in: instance.gizmo)
            guard let data = try await interactive({ try await app.markUpImage(at: url) }) else { return NSNull() }
            return ["path": try Self.temporary(data, ext: data.starts(with: [0x89, 0x50]) ? "png" : "jpg")]

        case "subscribe":
            if !(preview && string("event") == "clipboard") { instance.events.insert(string("event")) }
            return true

        case "quickLook":
            let urls = (a["paths"] as? [String] ?? []).map { Self.url($0, in: instance.gizmo) }
            guard !urls.isEmpty else { return false }
            NoteImagePreview.show(urls, at: a["index"] as? Int ?? 0)
            return true

        default:
            throw WebGizmo.Problem("gizmate has no method \(method). README.md in ~/Gizmos lists them.")
        }
    }

    // MARK: - Helpers

    /// The app a press came from, else the one in front now (never Gizmate).
    static func frontApp(_ instance: WebGizmoInstance) -> NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication
        return instance.source ?? (front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front)
    }

    static func url(_ path: String, in gizmo: WebGizmo) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix("file://"), let url = URL(string: expanded) { return url }
        return expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : gizmo.folder.appending(path: expanded)
    }

    /// A path, a file URL or a data URL, as bytes.
    static func bytes(_ source: String) throws -> Data {
        if source.hasPrefix("data:"), let comma = source.firstIndex(of: ",") {
            guard let data = Data(base64Encoded: String(source[source.index(after: comma)...])) else { throw WebGizmo.Problem("bad data URL") }
            return data
        }
        let path = source.hasPrefix("file://") ? (URL(string: source)?.path ?? source) : (source as NSString).expandingTildeInPath
        return try Data(contentsOf: URL(fileURLWithPath: path))
    }

    /// Models take a few megabytes at most; a Retina screenshot is more.
    static func visionImage(_ source: String) throws -> ImageInput {
        let data = try bytes(source)
        let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
        guard data.count > 3_000_000, let image = NSImage(data: data), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return ImageInput(data: data, mediaType: isPNG ? "image/png" : "image/jpeg")
        }
        let scale = min(1, 2000 / CGFloat(max(cg.width, cg.height)))
        let size = NSSize(width: CGFloat(cg.width) * scale, height: CGFloat(cg.height) * scale)
        let resized = NSImage(size: size, flipped: false) { rect in image.draw(in: rect); return true }
        guard let tiff = resized.tiffRepresentation,
              let jpeg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        else { return ImageInput(data: data, mediaType: isPNG ? "image/png" : "image/jpeg") }
        return ImageInput(data: jpeg, mediaType: "image/jpeg")
    }

    /// On-device text recognition: every line with its box, as fractions of
    /// the picture from its top-left corner.
    /// One window, without its shadow and without what covers it, at the screen's own resolution.
    static func captureWindow(_ id: CGWindowID) async throws -> String {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let window = content.windows.first(where: { $0.windowID == id }) else {
            throw WebGizmo.Problem("screenshot: window \(id) cannot be captured (closed, or Screen Recording is off)")
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        config.width = Int(window.frame.width * scale)
        config.height = Int(window.frame.height * scale)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw WebGizmo.Problem("screenshot: the window's picture could not be written")
        }
        return try temporary(png, ext: "png")
    }

    nonisolated static func recognizeText(in url: URL) async throws -> [String: Any] {
        try await Task.detached(priority: .userInitiated) { () throws -> [String: Any] in
            guard let image = NSImage(contentsOf: url), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw WebGizmo.Problem("ocr: \(url.lastPathComponent) is not a picture")
            }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            try VNImageRequestHandler(cgImage: cg).perform([request])
            let lines: [[String: Any]] = (request.results ?? []).compactMap { line in
                guard let text = line.topCandidates(1).first?.string else { return nil }
                let box = line.boundingBox
                return ["text": text, "x": box.minX, "y": 1 - box.maxY, "width": box.width, "height": box.height]
            }
            return ["text": lines.compactMap { $0["text"] as? String }.joined(separator: "\n"), "lines": lines,
                    "width": cg.width, "height": cg.height]
        }.value
    }

    static func temporary(_ data: Data, ext: String) throws -> String {
        let url = FileManager.default.temporaryDirectory.appending(path: "gizmate-\(UUID().uuidString).\(ext)")
        try data.write(to: url)
        return url.path
    }

    /// `zsh -c command` with `args` as $1, $2..., so a path with spaces needs no quoting.
    nonisolated static func exec(_ command: String, args: [String], cwd: URL, stdin: String?, timeout: Double,
                                 env extra: [String: String] = [:]) async -> [String: Any] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-c", command, "gizmo"] + args
                process.currentDirectoryURL = cwd
                var env = ProcessInfo.processInfo.environment
                let home = FileManager.default.homeDirectoryForCurrentUser.path
                env["PATH"] = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"].joined(separator: ":")
                process.environment = env.merging(extra) { $1 }
                let out = Pipe(), err = Pipe(), input = Pipe()
                process.standardOutput = out
                process.standardError = err
                process.standardInput = input
                do { try process.run() } catch {
                    return continuation.resume(returning: ["code": -1, "stdout": "", "stderr": error.localizedDescription])
                }
                DispatchQueue.global().async {
                    if let stdin { input.fileHandleForWriting.write(Data(stdin.utf8)) }
                    try? input.fileHandleForWriting.close()
                }
                let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
                var errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                let outData = out.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                process.waitUntilExit()
                killer.cancel()
                continuation.resume(returning: ["code": Int(process.terminationStatus),
                                                "stdout": String(decoding: outData, as: UTF8.self),
                                                "stderr": String(decoding: errData, as: UTF8.self)])
            }
        }
    }

    private static let `private`: Set<String> = ["ax.find", "ax.focused", "transcribe", "selection", "clipboard.read", "fs.read", "ask", "dictate", "notes.list",
                                                  "context", "readPage", "ocr", "text.clean", "text.unwrap", "image.qr"]

    static func shape(_ value: Any?) -> String {
        if let s = value as? String { return "<\(s.count) characters>" }
        if let d = value as? [String: Any] { return "{" + d.keys.sorted().map { "\($0): \(shape(d[$0]))" }.joined(separator: ", ") + "}" }
        if let list = value as? [Any] { return "[\(list.count) item\(list.count == 1 ? "" : "s")]" }
        return brief(value)
    }

    static func brief(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "null" }
        let text: String
        if let s = value as? String { text = "\"\(s)\"" }
        else if JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value) { text = String(decoding: data, as: UTF8.self) }
        else { text = "\(value)" }
        return text.count > 160 ? String(text.prefix(160)) + "…" : text
    }
}
