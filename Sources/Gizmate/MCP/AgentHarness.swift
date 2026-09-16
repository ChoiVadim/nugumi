import Foundation

/// A coding agent that can be pointed at Gizmate's MCP server with one
/// command — its own registration command, never a hand-edited config file.
enum AgentHarness: String, CaseIterable, Identifiable {
    case claudeCode
    case codex

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        }
    }

    var commandName: String {
        switch self {
        case .claudeCode: return "claude"
        case .codex: return "codex"
        }
    }

    /// Where the CLIs land: Homebrew and npm globals, the native installers'
    /// `~/.local/bin`, Claude Code's own `~/.claude/local`. A Finder-launched
    /// app has `PATH=/usr/bin:/bin:/usr/sbin:/sbin`, so these are searched
    /// explicitly rather than trusting the environment.
    static func searchDirectories(home: String) -> [String] {
        [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            (home as NSString).appendingPathComponent(".local/bin"),
            (home as NSString).appendingPathComponent(".claude/local"),
        ]
    }

    func executable(
        in directories: [String] = AgentHarness.searchDirectories(home: NSHomeDirectory()),
        fileManager: FileManager = .default
    ) -> URL? {
        for directory in directories {
            let candidate = (directory as NSString).appendingPathComponent(commandName)
            if fileManager.isExecutableFile(atPath: candidate) { return URL(fileURLWithPath: candidate) }
        }
        return nil
    }

    /// The arguments after the harness's own command name. Everything after
    /// `--` is the server command; `--socket` is only added when the app runs
    /// on an isolated data root the shim could not otherwise know about.
    func registrationArguments(shim: URL, socket: URL?) -> [String] {
        var server = [shim.path, "mcp"]
        if let socket { server += ["--socket", socket.path] }
        switch self {
        case .claudeCode: return ["mcp", "add", "--scope", "user", "gizmate", "--"] + server
        case .codex: return ["mcp", "add", "gizmate", "--"] + server
        }
    }

    /// The same registration as one line for a terminal, for when the app
    /// cannot run the CLI itself.
    func registrationCommand(shim: URL, socket: URL?) -> String {
        ([commandName] + registrationArguments(shim: shim, socket: socket)).map(Self.quoted).joined(separator: " ")
    }

    private static func quoted(_ word: String) -> String {
        word.contains(" ") ? "\"\(word)\"" : word
    }
}

enum AgentHarnessConnectResult: Equatable {
    case success(String)
    case failure(String)
}

/// Runs a harness CLI once and reports what it said. `claude` and `codex`
/// are often `#!/usr/bin/env node` shims, so the search directories and the
/// executable's own directory are put on PATH ahead of whatever a
/// Finder-launched app inherited.
enum AgentHarnessRegistrar {
    static func run(executable: URL, arguments: [String], home: String, timeout: Duration = .seconds(30)) async -> AgentHarnessConnectResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        let ahead = [executable.deletingLastPathComponent().path] + AgentHarness.searchDirectories(home: home)
        environment["PATH"] = (ahead + [environment["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        process.standardInput = FileHandle.nullDevice

        // Drain the pipe while the process runs; a CLI that says more than a
        // pipe buffer's worth before exiting would otherwise wait on us
        // while we wait on it.
        let reader = output.fileHandleForReading
        let collected = Task.detached { reader.readDataToEndOfFile() }
        var launchError: Error?
        let watchdog = Task {
            try await Task.sleep(for: timeout)
            if process.isRunning { process.terminate() }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            process.terminationHandler = { _ in continuation.resume() }
            do { try process.run() } catch {
                launchError = error
                continuation.resume()
            }
        }
        watchdog.cancel()
        // The termination handler fires only for a process that ran; a launch
        // failure resumed the continuation itself, above.
        if let launchError {
            return .failure("Could not run \(executable.lastPathComponent): \(launchError.localizedDescription)")
        }
        let text = String(decoding: await collected.value, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if process.terminationReason == .uncaughtSignal {
            return .failure("\(executable.lastPathComponent) was interrupted. \(text)".trimmingCharacters(in: .whitespaces))
        }
        return process.terminationStatus == 0
            ? .success(text)
            : .failure(text.isEmpty ? "\(executable.lastPathComponent) exited with status \(process.terminationStatus)." : text)
    }
}

/// The one line Home shows. It names `gizmo setup`, which prints everything an
/// agent needs — so the line stays short and the instructions can grow.
enum AgentConnectCommand {
    static func line(shim: URL, socket: URL?) -> String {
        var command = "\(shim.path) setup"
        if let socket { command += " --socket \(socket.path)" }
        return "Set up Gizmate: run \"\(command)\" and follow what it prints."
    }
}

/// The config every other MCP client reads: Claude Desktop, Cursor, and the
/// rest all take this `mcpServers` shape.
enum MCPClientConfig {
    static func json(shim: URL, socket: URL?) -> String {
        var args = ["mcp"]
        if let socket { args += ["--socket", socket.path] }
        let server: [String: Any] = ["command": shim.path, "args": args]
        let config: [String: Any] = ["mcpServers": ["gizmate": server]]
        let data = try! JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
}
