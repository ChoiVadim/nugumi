import Foundation

/// Gemini on a Google AI Pro/Ultra plan, through the person's own `agy`
/// (Antigravity CLI) over ACP, as Leviosa runs it: JSON-RPC 2.0 on stdio,
/// one process kept for the app's life. The login is agy's own, in the
/// system keychain, so someone who already uses agy is already signed in.
/// Text only, and slow on Google's side: about a minute for a short answer
/// when this was written.
enum AntigravityCLI {
    static var executable: URL? { CLITools.path("agy") }
    static let installCommand = "curl -fsSL https://antigravity.google/cli/install.sh | bash"

    static func status() async -> CLIStatus.State {
        guard executable != nil else { return .notInstalled }
        do {
            _ = try await AntigravityConnection.shared.newSession()
            return .signedIn
        } catch {
            return .signedOut
        }
    }

    /// agy opens the browser on its own localhost redirect.
    static func signIn() async throws {
        _ = try await AntigravityConnection.shared.call("authenticate", ["methodId": "oauth-personal"], timeout: 300)
    }

    /// Signs agy out on this Mac, the terminal's included.
    static func signOut() async {
        _ = try? await AntigravityConnection.shared.call("logout", [:])
    }

    /// `agy models`: `id<TAB>name` lines. The effort is part of the id.
    static func models() async -> [CloudModelDiscovery.DiscoveredModel] {
        guard let executable else { return [] }
        var env = CLITools.environment
        env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        let (_, output) = await CLIProcess.run(executable, ["models"], environment: env, timeout: 30)
        return output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2, parts[0].range(of: #"^[\w.-]+$"#, options: .regularExpression) != nil else { return nil }
            return .init(id: parts[0], displayName: parts[1])
        }
    }
}

/// The one `agy acp` process: requests by id, `session/update` notifications
/// to whoever owns the session, and every request from agy (permissions,
/// files) refused, since a gizmo's call has no tools.
final class AntigravityConnection: @unchecked Sendable {
    static let shared = AntigravityConnection()

    private let lock = NSLock()
    private var process: CLIProcess?
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var listeners: [String: ([String: Any]) -> Void] = [:]

    private static var geminiDirectory: URL { GizmatePaths.root.appending(path: "antigravity/.gemini") }

    /// The agent every call runs as: no tools, and the gizmo's own
    /// instructions at the top of each message (agy reads its system prompt
    /// from this file, so a per-call prompt would make calls wait in line).
    private static func writeAgent() throws {
        let file = geminiDirectory.appending(path: "config/agents/gizmate/agent.md")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try """
        ---
        name: gizmate
        mainAgent: true
        tools: [command_status]
        ---
        You are the model behind a Mac app's tools. Each message starts with <instructions> written by the tool:
        they are your system prompt for that message. Follow them exactly and reply with only what they ask for.
        """.write(to: file, atomically: true, encoding: .utf8)
    }

    private func connection() async throws -> CLIProcess {
        if let process = lock.withLock({ self.process }), process.isRunning { return process }
        guard let executable = AntigravityCLI.executable else { throw CLIError("Antigravity is not installed. Install it on the Providers page.") }
        try Self.writeAgent()
        var env = CLITools.environment
        env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        let process = CLIProcess(executable, ["acp", "--gemini-dir", Self.geminiDirectory.path, "--agent", "gizmate"],
                                 environment: env, directory: Self.geminiDirectory.deletingLastPathComponent())
        process.onLine = { [weak self] line in self?.receive(line) }
        process.onExit = { [weak self] status, errors in self?.closed("Antigravity stopped (exit \(status))\(errors.isEmpty ? "" : ": \(errors)")") }
        try process.start()
        lock.withLock { self.process = process }
        _ = try await call("initialize", [
            "protocolVersion": 1,
            "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false],
            "clientInfo": ["name": "gizmate", "version": "1"],
        ], connecting: process)
        return process
    }

    func call(_ method: String, _ params: [String: Any], timeout: TimeInterval = 60, connecting: CLIProcess? = nil) async throws -> [String: Any] {
        let process: CLIProcess
        if let connecting { process = connecting } else { process = try await connection() }
        let id = lock.withLock { nextID += 1; return nextID }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
            self?.finish(id, .failure(CLIError("Antigravity did not answer \(method) in \(Int(timeout)) seconds.")))
        }
        return try await withCheckedThrowingContinuation { continuation in
            lock.withLock { pending[id] = continuation }
            process.send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        }
    }

    func newSession() async throws -> String {
        let result = try await call("session/new", ["cwd": Self.geminiDirectory.deletingLastPathComponent().path, "mcpServers": []], timeout: 30)
        guard let id = result["sessionId"] as? String else { throw CLIError("Antigravity started no session.") }
        return id
    }

    func listen(_ session: String, _ handler: (([String: Any]) -> Void)?) {
        lock.withLock { listeners[session] = handler }
    }

    private func finish(_ id: Int, _ result: Result<[String: Any], Error>) {
        guard let continuation = lock.withLock({ pending.removeValue(forKey: id) }) else { return }
        continuation.resume(with: result)
    }

    private func receive(_ line: String) {
        guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return }
        if let method = message["method"] as? String {
            if let id = message["id"] {
                lock.withLock { process }?.send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Gizmate gives this call no tools."]])
            } else if method == "session/update", let params = message["params"] as? [String: Any],
                      let session = params["sessionId"] as? String {
                lock.withLock { listeners[session] }?(params["update"] as? [String: Any] ?? [:])
            }
            return
        }
        guard let id = message["id"] as? Int else { return }
        if let error = message["error"] as? [String: Any] {
            finish(id, .failure(CLIError("Antigravity: \(error["message"] as? String ?? "error \(error["code"] ?? "")")")))
        } else {
            finish(id, .success(message["result"] as? [String: Any] ?? [:]))
        }
    }

    private func closed(_ reason: String) {
        let waiting = lock.withLock {
            let all = pending.values
            pending = [:]
            process = nil
            return Array(all)
        }
        waiting.forEach { $0.resume(throwing: CLIError(reason)) }
    }
}

struct AntigravityClient: LLMBackend {
    let model: String

    func complete(systemPrompt: String, userPrompt: String, images: [ImageInput], thinkingLevel: ThinkingLevel,
                  onPartial: @escaping (String) -> Void) async throws -> String {
        guard images.isEmpty else { throw CLIError("Antigravity cannot look at pictures. Pick another model for this slot.") }
        let connection = AntigravityConnection.shared
        let session = try await connection.newSession()
        defer { connection.listen(session, nil) }
        _ = try await connection.call("session/set_model", ["sessionId": session, "modelId": model], timeout: 30)
        let text = Locked("")
        connection.listen(session) { update in
            guard update["sessionUpdate"] as? String == "agent_message_chunk",
                  let piece = (update["content"] as? [String: Any])?["text"] as? String else { return }
            onPartial(text.mutate { $0 += piece; return $0 })
        }
        let prompt = "<instructions>\n\(systemPrompt)\n</instructions>\n\n\(userPrompt)"
        let result = try await connection.call("session/prompt", ["sessionId": session, "prompt": [["type": "text", "text": prompt]]], timeout: 300)
        if result["stopReason"] as? String == "refusal" {
            throw CLIError("Antigravity refused, or the plan's limit is reached.")
        }
        return text.value
    }
}

/// A value several queues read and write.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func mutate<T>(_ body: (inout Value) -> T) -> T { lock.withLock { body(&stored) } }
}
