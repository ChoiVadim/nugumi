import Foundation

struct CLIError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Claude through the person's own `claude` (Claude Code), as Leviosa runs it:
/// Anthropic's terms let a subscription be used only through an unmodified
/// Claude Code, so Gizmate never holds a Claude token. The CLI owns sign-in,
/// storage and refresh, and it is the same login the Home terminal uses.
/// A call is one `claude --print` process, 1.3 to 1.5 s to the first token.
enum ClaudeCLI {
    static var executable: URL? { CLITools.path("claude") }
    static let installCommand = "curl -fsSL https://claude.ai/install.sh | bash"

    static func status() async -> CLIStatus.State {
        guard let executable else { return .notInstalled }
        let (code, output) = await CLIProcess.run(executable, ["auth", "status", "--json"], timeout: 10)
        guard let json = (try? JSONSerialization.jsonObject(with: Data(output.utf8))) as? [String: Any] else {
            return code == 0 ? .signedIn : .signedOut
        }
        return (json["loggedIn"] as? Bool) == true ? .signedIn : .signedOut
    }

    /// `claude auth login`: the CLI opens the browser and finishes through
    /// its own localhost callback. That link goes only to `$BROWSER`, so it
    /// points at a script that opens it.
    static func signIn() async throws {
        guard let executable else { throw CLIError("Install Claude Code first.") }
        var env = CLITools.environment
        env["BROWSER"] = try browserScript().path
        let process = CLIProcess(executable, ["auth", "login"], environment: env)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                process.onExit = { status, errors in
                    if status == 0 { continuation.resume() }
                    else { continuation.resume(throwing: CLIError(errors.isEmpty ? "Claude sign-in stopped." : errors)) }
                }
                do { try process.start() } catch { continuation.resume(throwing: error) }
            }
        } onCancel: { process.terminate() }
    }

    /// Signs the CLI out on this Mac, the terminal's `claude` included.
    static func signOut() async {
        guard let executable else { return }
        _ = await CLIProcess.run(executable, ["auth", "logout"])
    }

    private static func browserScript() throws -> URL {
        let url = GizmatePaths.root.appending(path: "cli/open-browser.sh")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\nexec /usr/bin/open \"$1\"\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    // MARK: Models

    /// Reasoning levels each model takes, by the name the CLI gives it.
    nonisolated(unsafe) static var efforts: [String: [String]] = [:]

    /// The models this subscription has, from the CLI's own `initialize`:
    /// aliases (`haiku`, `sonnet`, `opus`) that follow each new release.
    static func models() async -> [CloudModelDiscovery.DiscoveredModel] {
        guard let executable else { return [] }
        let process = CLIProcess(executable, ["--print", "--verbose", "--input-format", "stream-json", "--output-format", "stream-json",
                                              "--strict-mcp-config", "--tools", "", "--no-session-persistence"])
        let response: [String: Any]? = await withCheckedContinuation { continuation in
            let once = Once()
            process.onLine = { line in
                guard let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                      json["type"] as? String == "control_response" else { return }
                let body = (json["response"] as? [String: Any])?["response"] as? [String: Any]
                once.run { continuation.resume(returning: body) }
            }
            process.onExit = { _, _ in once.run { continuation.resume(returning: nil) } }
            do { try process.start() } catch { return once.run { continuation.resume(returning: nil) } }
            process.send(["type": "control_request", "request_id": "models", "request": ["subtype": "initialize"]])
            DispatchQueue.global().asyncAfter(deadline: .now() + 15) { once.run { continuation.resume(returning: nil) } }
        }
        process.terminate()
        var seen = Set<String>()
        var found: [CloudModelDiscovery.DiscoveredModel] = []
        for model in response?["models"] as? [[String: Any]] ?? [] {
            guard let value = model["value"] as? String, value != "default" else { continue }
            let resolved = model["resolvedModel"] as? String ?? value
            guard seen.insert(resolved).inserted else { continue }
            efforts[value] = model["supportedEffortLevels"] as? [String] ?? []
            let name = model["displayName"] as? String ?? value
            found.append(.init(id: value, displayName: "Claude \(name)"))
        }
        return found
    }
}

/// One `claude --print` per call: the gizmo's system prompt replaces
/// Claude Code's own, no tools, no session kept.
struct ClaudeCLIClient: LLMBackend {
    let model: String

    func complete(systemPrompt: String, userPrompt: String, images: [ImageInput], thinkingLevel: ThinkingLevel,
                  onPartial: @escaping (String) -> Void) async throws -> String {
        guard let executable = ClaudeCLI.executable else { throw CLIError("Claude Code is not installed. Install it on the Providers page.") }
        let promptFile = FileManager.default.temporaryDirectory.appending(path: "gizmate-claude-\(UUID().uuidString).md")
        try systemPrompt.write(to: promptFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: promptFile.path)
        defer { try? FileManager.default.removeItem(at: promptFile) }

        let thinking = thinkingLevel != .low
        var arguments = ["--print", "--verbose", "--input-format", "stream-json", "--output-format", "stream-json",
                         "--include-partial-messages", "--strict-mcp-config", "--tools", "",
                         "--system-prompt-file", promptFile.path, "--model", model,
                         "--settings", "{\"alwaysThinkingEnabled\":\(thinking)}", "--no-session-persistence"]
        let effort = thinkingLevel.rawValue
        if thinking, ClaudeCLI.efforts[model].map({ $0.contains(effort) }) ?? true {
            arguments += ["--effort", effort]
        }
        let process = CLIProcess(executable, arguments)
        let content: Any = images.isEmpty ? userPrompt : images.map { image -> [String: Any] in
            ["type": "image", "source": ["type": "base64", "media_type": image.mediaType, "data": image.base64String]]
        } + [["type": "text", "text": userPrompt]]

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                let once = Once()
                var text = ""
                process.onLine = { line in
                    guard let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return }
                    switch json["type"] as? String {
                    case "stream_event":
                        let delta = ((json["event"] as? [String: Any])?["delta"] as? [String: Any])
                        if delta?["type"] as? String == "text_delta", let piece = delta?["text"] as? String {
                            text += piece
                            onPartial(text)
                        }
                    case "result":
                        process.closeInput()
                        if json["is_error"] as? Bool == true {
                            let message = json["result"] as? String ?? (json["errors"] as? [String])?.joined(separator: " ") ?? "Claude failed."
                            once.run { continuation.resume(throwing: CLIError("Claude: \(message)")) }
                        } else {
                            once.run { continuation.resume(returning: text.isEmpty ? json["result"] as? String ?? "" : text) }
                        }
                    default: break
                    }
                }
                process.onExit = { status, errors in
                    once.run { continuation.resume(throwing: CLIError("Claude stopped (exit \(status))\(errors.isEmpty ? "" : ": \(errors)")")) }
                }
                do { try process.start() } catch { return once.run { continuation.resume(throwing: error) } }
                process.send(["type": "user", "message": ["role": "user", "content": content]])
            }
        } onCancel: { process.terminate() }
    }
}

/// Resumes a continuation at most once, from whichever callback gets there first.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ body: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return }
        done = true
        body()
    }
}
