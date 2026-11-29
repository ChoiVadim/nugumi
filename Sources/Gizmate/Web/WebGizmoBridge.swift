import AppKit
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
                    let shown = Self.private.contains(method) ? Self.shape(result) : Self.brief(result)
                    self.instance?.log("\(method)(\(Self.brief(args))) → \(shown) [\(Int(Date().timeIntervalSince(started) * 1000)) ms]")
                    replyHandler(result ?? NSNull(), nil)
                } catch {
                    let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    self.instance?.log("error: \(method)(\(Self.brief(args))) failed: \(text)")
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

        switch method {
        case "selection":
            if instance.mode != .live { return instance.selection }
            return await WebGizmos.shared.readSelectionNow()

        case "finderSelection":
            if preview { return test["files"] ?? [] }
            return ToolContext.readFiles().map(\.path)

        case "frontApp":
            let front = NSWorkspace.shared.frontmostApplication
            let app = instance.source ?? (front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front)
            guard let app else { return NSNull() }
            return ["name": app.localizedName ?? "", "bundleID": app.bundleIdentifier ?? "", "pid": Int(app.processIdentifier)]

        case "clipboard.read":
            if preview { return ["text": test["clipboard"] as? String ?? WebGizmoAssets.sampleSelection] }
            let board = NSPasteboard.general
            var out: [String: Any] = [:]
            if let text = ClipboardWatcher.text(of: board) { out["text"] = text }
            if let png = ClipboardWatcher.png(board) { out["image"] = try Self.temporary(png, ext: "png") }
            if let file = ClipboardWatcher.file(of: board) { out["file"] = file.path }
            return out

        case "clipboard.write":
            guard acts("clipboard.write") else { return true }
            let board = NSPasteboard.general
            if let image = a["image"] as? String {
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
            guard acts("paste \(text.count) characters into the front app") else { return true }
            let front = NSWorkspace.shared.frontmostApplication
            guard let target = instance.source?.processIdentifier
                    ?? (front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front?.processIdentifier)
            else { throw WebGizmo.Problem("paste: no application to paste into") }
            instance.hidePanel()
            app.lastReplacementSourcePID = target
            app.replaceCurrentSelection(with: [(Data(text.utf8), .string)])
            return true

        case "screenshot":
            let mode = a["mode"] as? String ?? "area"
            if preview { return ["path": NSNull(), "text": test["screenshotText"] ?? "", "preview": true] }
            return try await interactive { () async throws -> Any in
                switch mode {
                case "area", "text":
                    let shot = try await app.captureToolScreenshot(readingText: mode == "text")
                    return ["path": shot.imageURL.path, "text": shot.text]
                case "screen":
                    let shot = try GizmateApp.writeCaptureFile(try await app.captureWholeScreen(), prefix: "screen")
                    return ["path": shot.imageURL.path]
                case "draw", "drawArea":
                    guard let capture = try await app.captureDrawnScreen(areaFirst: mode == "drawArea") else { return NSNull() }
                    return ["path": try GizmateApp.writeCaptureFile(capture, prefix: "drawn").imageURL.path]
                default:
                    throw WebGizmo.Problem("screenshot: mode is area, text, screen, draw or drawArea")
                }
            }

        case "ask":
            if preview { return test["ask"] as? String ?? "sample answer" }
            if let typed = await interactive({ await app.promptForToolInput(GizmateTool(name: string("prompt"))) }) { return typed }
            return NSNull()

        case "dictate":
            if preview { return test["dictate"] as? String ?? "sample dictation" }
            if let heard = await interactive({ await app.dictateToolInput() }) { return heard }
            return NSNull()

        case "llm":
            let scope: ModelUseScope = ["standard": .standard, "deep": .deep][string("model")] ?? .fast
            let images = try (a["images"] as? [String] ?? []).map(Self.visionImage)
            let modelID = app.modelID(for: scope)
            return try await LLMBackendFactory.backend(for: modelID).complete(
                systemPrompt: string("system"), userPrompt: string("prompt"), images: images,
                thinkingLevel: app.thinkingLevel(for: scope), onPartial: { _ in })

        case "notify":
            guard acts("notify \"\(string("title"))\"") else { return true }
            if app.isRunningFromAppBundle {
                GizmateApp.postGizmoNotification(title: string("title"), body: string("body"))
            } else {
                // ponytail: `swift run` has no bundle for UNUserNotificationCenter; osascript shows it instead.
                _ = await Self.exec("osascript -e 'on run argv' -e 'display notification (item 2 of argv) with title (item 1 of argv)' -e 'end run' \"$1\" \"$2\"",
                                    args: [string("title"), string("body")], cwd: instance.gizmo.folder, stdin: nil, timeout: 10)
            }
            return true

        case "speak":
            guard acts("speak \(string("text").count) characters") else { return true }
            let receipt = SpeechOut.speak(string("text"), rate: GizmoSpeechRate.words[string("rate")] ?? .normal,
                                          language: a["language"] as? String)
            if let reason = receipt?.notRead { throw WebGizmo.Problem(reason) }
            return true

        case "open":
            let target = string("target")
            guard acts("open \(target)") else { return true }
            let url = target.contains("://") || target.hasPrefix("mailto:") ? URL(string: target) : Self.url(target, in: instance.gizmo)
            guard let url else { throw WebGizmo.Problem("open: \(target) is not a URL or a path") }
            return NSWorkspace.shared.open(url)

        case "reveal":
            guard acts("reveal \(string("path"))") else { return true }
            NSWorkspace.shared.activateFileViewerSelecting([Self.url(string("path"), in: instance.gizmo)])
            return true

        case "exec":
            guard acts("exec \(string("command"))") else { return ["code": 0, "stdout": "", "stderr": "", "preview": true] }
            let cwd = (a["cwd"] as? String).map { Self.url($0, in: instance.gizmo) } ?? instance.gizmo.folder
            return await Self.exec(string("command"), args: (a["args"] as? [Any] ?? []).map { "\($0)" }, cwd: cwd,
                                   stdin: a["stdin"] as? String, timeout: a["timeout"] as? Double ?? 120)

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

        case "fs.list":
            let folder = Self.url(string("path"), in: instance.gizmo)
            let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey]
            let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                   options: a["hidden"] as? Bool == true ? [] : [.skipsHiddenFiles])
            return urls.map { url -> [String: Any] in
                let values = try? url.resourceValues(forKeys: Set(keys))
                return ["name": url.lastPathComponent, "path": url.path, "isDirectory": values?.isDirectory ?? false,
                        "size": values?.fileSize ?? 0,
                        "modified": (values?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000,
                        "created": (values?.creationDate?.timeIntervalSince1970 ?? 0) * 1000]
            }.sorted { ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "") }

        case "notes.add":
            guard acts("add a note") else { return "preview-note" }
            return app.notesStore.add(title: string("title"), text: string("text")).id.uuidString

        case "close":
            instance.close()
            return true

        case "resize":
            instance.resize(NSSize(width: a["width"] as? Double ?? instance.gizmo.size.width,
                                   height: a["height"] as? Double ?? instance.gizmo.size.height))
            return true

        case "subscribe":
            if string("event") == "clipboard", !preview { instance.hearsClipboard = true }
            return true

        default:
            throw WebGizmo.Problem("gizmate has no method \(method). README.md in ~/Gizmos lists them.")
        }
    }

    // MARK: - Helpers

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

    static func temporary(_ data: Data, ext: String) throws -> String {
        let url = FileManager.default.temporaryDirectory.appending(path: "gizmate-\(UUID().uuidString).\(ext)")
        try data.write(to: url)
        return url.path
    }

    /// `zsh -c command` with `args` as $1, $2..., so a path with spaces needs no quoting.
    nonisolated static func exec(_ command: String, args: [String], cwd: URL, stdin: String?, timeout: Double) async -> [String: Any] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-c", command, "gizmo"] + args
                process.currentDirectoryURL = cwd
                var env = ProcessInfo.processInfo.environment
                let home = FileManager.default.homeDirectoryForCurrentUser.path
                env["PATH"] = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"].joined(separator: ":")
                process.environment = env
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

    private static let `private`: Set<String> = ["selection", "clipboard.read", "fs.read", "ask", "dictate"]

    static func shape(_ value: Any?) -> String {
        if let s = value as? String { return "<\(s.count) characters>" }
        if let d = value as? [String: Any] { return "{" + d.keys.sorted().map { "\($0): \(shape(d[$0]))" }.joined(separator: ", ") + "}" }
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
