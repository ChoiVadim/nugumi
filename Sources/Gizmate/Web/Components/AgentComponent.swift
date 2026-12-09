import Foundation

/// `gizmate.agent`: the person's own Claude Code or Codex working a task
/// through with tools, headless, in a folder of its own. `llm` is one answer
/// with no tools; this is minutes of searching, reading and making files. The
/// MCP connections in settings.json go along, their keys through the
/// environment, so neither a file nor `ps` shows one.
enum AgentComponent: WebGizmoComponent {
    static let namespace = "agent"

    static let js = """
        agent: (task, options = {}) => {
          const id = 'a' + Math.random().toString(36).slice(2);
          const { onEvent, ...rest } = options;
          listeners['agent:' + id] = [(e) => { if (typeof onEvent === 'function') onEvent(e) }];
          const run = post('agent.run', { id, task: String(task), ...rest }).finally(() => { delete listeners['agent:' + id] });
          run.stop = () => post('agent.stop', { id });
          return run;
        },
    """

    static let docs = """
    // An agent: the person's own Claude Code or Codex working a task through with tools (web search, reading pages,
    // commands, and every MCP connection in settings.json) in a folder of its own. Minutes, and their subscription
    agent(task, {harness?: 'claude' | 'codex', model?, readOnly?, onEvent?: (e) => void}?): Promise<{text, files, folder}> & {stop()}
        // e is {type: 'text', text} as it writes and {type: 'tool', name, detail} as it acts. text is its last answer;
        // files are the paths it made in folder (pictures, a report). Ask for files by name in the task to get them.
        // harness: claude when installed, else codex. readOnly: it reads and searches but changes nothing on the Mac
        // (MCP tools still run). stop() ends it and resolves with what it had. Not run in a preview: resolves null
        // Known steps (write 5 prompts, make 5 images) are faster as llm + mcp.call; an agent is for open work like research
    """

    /// What a run has said so far, filled from the output queue.
    private final class Run: @unchecked Sendable {
        let lock = NSLock()
        var text = ""
        var error: String?
        var pending = Data()
        var errors = Data()
    }

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        let id = call.string("id")
        switch call.name {
        case "run":
            guard call.acts("agent: \(call.string("task").prefix(80))") else { return NSNull() }
            return try await run(call, id: id)
        case "stop":
            guard let running = call.instance.processes[id] else { return false }
            running.process.terminate()
            return true
        default:
            throw call.unknown()
        }
    }

    private static func run(_ call: WebGizmoCall, id: String) async throws -> Any? {
        let harness = call.args["harness"] as? String ?? (CLITools.path("claude") != nil ? "claude" : "codex")
        guard ["claude", "codex"].contains(harness) else { throw WebGizmo.Problem("agent: harness is claude or codex, not \(harness)") }
        guard let executable = CLITools.path(harness) else { throw WebGizmo.Problem("agent: \(harness) is not installed") }
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: "")
        let folder = call.instance.gizmo.folder.appending(path: ".gizmate/data/agent/\(stamp)-\(id)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var environment = CLITools.environment
        let connections = MCPConnection.all()
        for (name, connection) in connections {
            environment[envName(name)] = connection.header?.value
            if let value = connection.header?.value, value.hasPrefix("Bearer ") { environment[envName(name) + "_TOKEN"] = String(value.dropFirst(7)) }
        }
        let readOnly = call.bool("readOnly") == true
        let model = call.args["model"] as? String
        let arguments = harness == "claude"
            ? claudeArguments(connections, readOnly: readOnly, model: model)
            : codexArguments(connections, folder: folder, readOnly: readOnly, model: model)

        let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = folder
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        let state = Run()
        weak let instance = call.instance
        output.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { handle.readabilityHandler = nil; return }
            state.lock.lock()
            state.pending.append(chunk)
            var lines: [String] = []
            while let newline = state.pending.firstIndex(of: 0x0A) {
                lines.append(String(decoding: state.pending[..<newline], as: UTF8.self))
                state.pending.removeSubrange(...newline)
            }
            state.lock.unlock()
            for line in lines {
                guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
                let parsed = harness == "claude" ? claudeEvents(object) : codexEvents(object)
                state.lock.lock()
                if let final = parsed.final { state.text = final }
                if let failure = parsed.error { state.error = failure }
                state.lock.unlock()
                for event in parsed.events { Task { @MainActor in instance?.emit("agent:\(id)", event) } }
            }
        }
        errors.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { handle.readabilityHandler = nil; return }
            state.lock.lock()
            state.errors = (state.errors + chunk).suffix(2000)
            state.lock.unlock()
        }

        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { finished in
                // Let the last lines land before the answer.
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { continuation.resume(returning: finished.terminationStatus) }
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                return continuation.resume(throwing: error)
            }
            call.instance.processes[id] = (process, input)
            input.fileHandleForWriting.write(Data(call.string("task").utf8))
            try? input.fileHandleForWriting.close()
        }
        call.instance.processes[id] = nil

        let (text, failure, tail) = state.lock.withLock { (state.text, state.error, String(decoding: state.errors, as: UTF8.self)) }
        let stopped = process.terminationReason == .uncaughtSignal
        if text.isEmpty, !stopped, status != 0 || failure != nil {
            let lastLine = tail.split(separator: "\n").last(where: { !$0.contains(" WARN ") }).map(String.init) ?? ""
            throw WebGizmo.Problem("agent (\(harness)): \(failure ?? (lastLine.isEmpty ? "exited with \(status)" : lastLine))")
        }
        return ["text": text, "files": files(in: folder), "folder": folder.path]
    }

    // MARK: Claude Code

    private static func claudeArguments(_ connections: [String: MCPConnection], readOnly: Bool, model: String?) -> [String] {
        var servers: [String: Any] = [:]
        for (name, connection) in connections {
            var server: [String: Any] = ["type": "http", "url": connection.url]
            // Claude expands ${VAR} in an MCP config, so the key stays in the environment.
            if let header = connection.header { server["headers"] = [header.name: "${\(envName(name))}"] }
            servers[name] = server
        }
        let config = (try? JSONSerialization.data(withJSONObject: ["mcpServers": servers])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        var arguments = ["--print", "--verbose", "--output-format", "stream-json", "--no-session-persistence",
                         "--strict-mcp-config", "--mcp-config=\(config)"]
        if readOnly {
            let reading = "Read,Glob,Grep,WebSearch,WebFetch"
            arguments += ["--tools=\(reading)", "--allowedTools=\(([reading] + connections.keys.map { "mcp__\($0)" }).joined(separator: ","))"]
        } else {
            arguments += ["--permission-mode", "bypassPermissions"]
        }
        if let model { arguments += ["--model", model] }
        return arguments
    }

    nonisolated private static func claudeEvents(_ object: [String: Any]) -> (events: [[String: Any]], final: String?, error: String?) {
        switch object["type"] as? String {
        case "assistant":
            let content = (object["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            let events: [[String: Any]] = content.compactMap { item in
                switch item["type"] as? String {
                case "text": return (item["text"] as? String).map { ["type": "text", "text": $0] }
                case "tool_use": return ["type": "tool", "name": item["name"] as? String ?? "", "detail": detail(item["input"])]
                default: return nil
                }
            }
            return (events, nil, nil)
        case "result":
            let result = object["result"] as? String
            return ([], result, (object["is_error"] as? Bool) == true ? (result ?? "failed") : nil)
        default:
            return ([], nil, nil)
        }
    }

    // MARK: Codex

    private static func codexArguments(_ connections: [String: MCPConnection], folder: URL, readOnly: Bool, model: String?) -> [String] {
        var arguments = ["exec", "--json", "--skip-git-repo-check", "-C", folder.path, "--sandbox", readOnly ? "read-only" : "workspace-write"]
        if !readOnly { arguments += ["-c", "sandbox_workspace_write.network_access=true"] }
        for (name, connection) in connections {
            arguments += ["-c", "mcp_servers.\(name).url=\(toml(connection.url))"]
            guard let header = connection.header else { continue }
            if header.name == "Authorization", header.value.hasPrefix("Bearer ") {
                arguments += ["-c", "mcp_servers.\(name).bearer_token_env_var=\(toml(envName(name) + "_TOKEN"))"]
            } else {
                arguments += ["-c", "mcp_servers.\(name).env_http_headers={\(toml(header.name))=\(toml(envName(name)))}"]
            }
        }
        if let model { arguments += ["-m", model] }
        return arguments + ["-"]
    }

    nonisolated private static func codexEvents(_ object: [String: Any]) -> (events: [[String: Any]], final: String?, error: String?) {
        let item = object["item"] as? [String: Any] ?? [:]
        switch (object["type"] as? String, item["type"] as? String) {
        case ("item.completed", "agent_message"):
            let text = item["text"] as? String ?? ""
            return ([["type": "text", "text": text]], text, nil)
        case ("item.started", "command_execution"):
            return ([["type": "tool", "name": "shell", "detail": item["command"] as? String ?? ""]], nil, nil)
        case ("item.started", "mcp_tool_call"):
            return ([["type": "tool", "name": "\(item["server"] as? String ?? "").\(item["tool"] as? String ?? "")", "detail": detail(item["arguments"])]], nil, nil)
        case ("item.started", "web_search"), ("item.completed", "web_search"):
            return object["type"] as? String == "item.started" ? ([["type": "tool", "name": "web_search", "detail": item["query"] as? String ?? ""]], nil, nil) : ([], nil, nil)
        case ("turn.failed", _), ("error", _):
            let message = (object["error"] as? [String: Any])?["message"] as? String ?? object["message"] as? String
            return ([], nil, message ?? "failed")
        default:
            return ([], nil, nil)
        }
    }

    // MARK: Parts

    /// The environment variable a connection's key travels in. Codex wants the
    /// bare token for a Bearer, so that one also goes as `<name>_TOKEN`.
    static func envName(_ connection: String) -> String {
        "GIZMATE_MCP_" + connection.uppercased().map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
    }

    private static func toml(_ text: String) -> String {
        (try? JSONSerialization.data(withJSONObject: [text])).map { String(String(decoding: $0, as: UTF8.self).dropFirst().dropLast()) } ?? "\"\""
    }

    /// One line saying what a tool was given: its query, URL or command, else its first value.
    nonisolated private static func detail(_ input: Any?) -> String {
        guard let input = input as? [String: Any] else { return "" }
        for key in ["query", "url", "command", "file_path", "pattern", "prompt"] { if let value = input[key] as? String { return String(value.prefix(200)) } }
        return input.values.compactMap { $0 as? String }.first.map { String($0.prefix(200)) } ?? ""
    }

    private static func files(in folder: URL) -> [String] {
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        return (walker?.allObjects as? [URL] ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .map(\.path).sorted()
    }
}
