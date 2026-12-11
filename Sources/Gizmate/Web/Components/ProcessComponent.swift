import AppKit

/// `gizmate.spawn`: a program that keeps running, with its output a line at
/// a time, input written to it, and a way to stop it. `exec` is for a
/// command that finishes; this is for a download, a server, a CLI you talk to.
enum ProcessComponent: WebGizmoComponent {
    static let namespace = "process"

    static let js = """
        spawn: (command, options = {}) => {
          const id = 'p' + Math.random().toString(36).slice(2);
          let finish;
          const done = new Promise((resolve) => { finish = resolve });
          listeners['proc:' + id] = [(e) => {
            if (e.line !== undefined && options.onLine) options.onLine(e.line, e.stream);
            if (e.exit !== undefined) { delete listeners['proc:' + id]; finish({ code: e.exit }) }
          }];
          const { onLine, ...rest } = options;
          const started = post('process.spawn', { id, command: String(command), ...rest });
          return { id, started, done, write: (text) => post('process.write', { id, text: String(text) }),
                   kill: (signal = 'TERM') => post('process.kill', { id, signal }) };
        },
        terminal: (command, options = {}) => post('process.terminal', { command: String(command ?? ''), ...options }),
        focusTerminal: (tty) => post('process.focusTerminal', { tty: String(tty) }),
    """

    static let docs = """
    // Programs that keep running
    spawn(command, {args?, cwd?, env?, onLine?: (line, 'stdout'|'stderr') => void}?): {id, started: Promise, done: Promise<{code}>, write(text), kill(signal?)}
        // zsh -c command with args as "$1"..., output a line at a time; it stops when the gizmo closes (a resident: when Gizmate quits)
    terminal(command?, {cwd?, app?: 'ghostty' | 'iterm' | 'terminal'}?): Promise<string>   // the person's own terminal app, in front:
        // a new tab in cwd (Terminal: a window) that runs command and stays open for them. app defaults to the one running, then
        // installed, in that order; returns which. For something they watch or answer; exec and spawn are for output you read
    focusTerminal(tty): Promise<boolean>          // brings the terminal tab on that tty ('ttys003', as system.processes gives) to the
        // front in Ghostty, iTerm or Terminal: jump to the agent that asked for you. false when no open tab has it
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        let id = call.string("id")
        switch call.name {
        case "spawn":
            guard call.acts("spawn \(call.string("command"))") else {
                call.instance.emit("proc:\(id)", ["exit": 0])
                return true
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-c", call.string("command"), "gizmo"] + (call.args["args"] as? [Any] ?? []).map { "\($0)" }
            process.currentDirectoryURL = (call.args["cwd"] as? String).map { WebGizmoBridge.url($0, in: call.instance.gizmo) } ?? call.instance.gizmo.folder
            var env = ProcessInfo.processInfo.environment
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            env["PATH"] = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"].joined(separator: ":")
            for (key, value) in call.args["env"] as? [String: Any] ?? [:] { env[key] = "\(value)" }
            process.environment = env
            let input = Pipe(), output = Pipe(), errors = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = errors
            weak var instance = call.instance
            for (pipe, stream) in [(output, "stdout"), (errors, "stderr")] {
                var pending = Data()
                pipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else { handle.readabilityHandler = nil; return }
                    pending.append(chunk)
                    while let newline = pending.firstIndex(of: 0x0A) {
                        let line = String(decoding: pending[..<newline], as: UTF8.self)
                        pending.removeSubrange(...newline)
                        Task { @MainActor in instance?.emit("proc:\(id)", ["line": line, "stream": stream]) }
                    }
                }
            }
            process.terminationHandler = { finished in
                let code = Int(finished.terminationStatus)
                // Let the last lines land before the exit.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    MainActor.assumeIsolated {
                        instance?.processes[id] = nil
                        instance?.emit("proc:\(id)", ["exit": code])
                    }
                }
            }
            try process.run()
            call.instance.processes[id] = (process, input)
            return Int(process.processIdentifier)
        case "terminal":
            return try await Terminals.open(call.string("command"), cwd: (call.args["cwd"] as? String).map { WebGizmoBridge.url($0, in: call.instance.gizmo).path },
                                            app: call.args["app"] as? String, call: call)
        case "focusTerminal":
            guard call.acts("bring the terminal on \(call.string("tty")) forward") else { return true }
            return await Terminals.focus(tty: call.string("tty"))
        case "write":
            guard let running = call.instance.processes[id] else { throw WebGizmo.Problem("process.write: \(id) is not running") }
            running.input.fileHandleForWriting.write(Data(call.string("text").utf8))
            return true
        case "kill":
            guard let running = call.instance.processes[id] else { return false }
            kill(running.process.processIdentifier, call.string("signal") == "KILL" ? SIGKILL : SIGTERM)
            return true
        default:
            throw call.unknown()
        }
    }
}

/// `gizmate.terminal`: a command in the person's own terminal, through each app's scripting dictionary.
enum Terminals {
    private static let apps: [(name: String, id: String)] = [("ghostty", "com.mitchellh.ghostty"), ("iterm", "com.googlecode.iterm2"), ("terminal", "com.apple.Terminal")]

    /// The tab whose tty this is, in whichever terminal has it, brought to the front.
    @MainActor
    static func focus(tty: String) async -> Bool {
        let path = tty.hasPrefix("/dev/") ? tty : "/dev/" + tty
        let scripts: [(id: String, source: String)] = [
            ("com.mitchellh.ghostty", """
            on run argv
              tell application "Ghostty"
                repeat with t in terminals
                  if tty of t is (item 1 of argv) then
                    focus t
                    activate
                    return "found"
                  end if
                end repeat
              end tell
              return ""
            end run
            """),
            ("com.googlecode.iterm2", """
            on run argv
              tell application "iTerm"
                repeat with w in windows
                  repeat with t in tabs of w
                    repeat with s in sessions of t
                      if tty of s is (item 1 of argv) then
                        select w
                        select t
                        select s
                        activate
                        return "found"
                      end if
                    end repeat
                  end repeat
                end repeat
              end tell
              return ""
            end run
            """),
            ("com.apple.Terminal", """
            on run argv
              tell application "Terminal"
                repeat with w in windows
                  repeat with t in tabs of w
                    if tty of t is (item 1 of argv) then
                      set selected of t to true
                      set index of w to 1
                      activate
                      return "found"
                    end if
                  end repeat
                end repeat
              end tell
              return ""
            end run
            """),
        ]
        for script in scripts where !NSRunningApplication.runningApplications(withBundleIdentifier: script.id).isEmpty {
            let result = await WebGizmoBridge.exec("osascript -e \"$1\" \"$2\"", args: [script.source, path],
                                                   cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 10)
            if (result["stdout"] as? String ?? "").contains("found") { return true }
        }
        return false
    }

    @MainActor
    static func open(_ command: String, cwd: String?, app wanted: String?, call: WebGizmoCall) async throws -> String {
        let installed = apps.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.id) != nil }
        let running = installed.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.id).isEmpty }
        let named: (name: String, id: String)? = wanted.flatMap { name in installed.first { $0.name == name.lowercased() } }
        guard let app = wanted == nil ? (running.first ?? installed.first) : named else {
            throw WebGizmo.Problem("terminal: \(wanted ?? "no terminal") is not installed")
        }
        guard call.acts("open \(app.name) and run \(command)") else { return app.name }
        let directory = cwd ?? FileManager.default.homeDirectoryForCurrentUser.path
        func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let line = "cd \(quoted(directory))" + (command.isEmpty ? "" : " && \(command)")
        let source: String
        switch app.name {
        case "ghostty":
            source = """
            on run argv
              tell application "Ghostty"
                activate
                set cfg to new surface configuration
                set initial working directory of cfg to item 1 of argv
                if item 2 of argv is not "" then set initial input of cfg to (item 2 of argv) & return
                if (count of windows) is 0 then
                  new window with configuration cfg
                else
                  new tab in front window with configuration cfg
                end if
              end tell
            end run
            """
        case "iterm":
            source = """
            on run argv
              tell application "iTerm"
                activate
                if (count of windows) is 0 then
                  create window with default profile
                else
                  tell current window to create tab with default profile
                end if
                tell current session of current window to write text (item 3 of argv)
              end tell
            end run
            """
        default:
            source = """
            on run argv
              tell application "Terminal"
                activate
                do script (item 3 of argv)
              end tell
            end run
            """
        }
        let result = await WebGizmoBridge.exec("osascript -e \"$1\" \"$2\" \"$3\" \"$4\"", args: [source, directory, command, line],
                                               cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 20)
        guard result["code"] as? Int == 0 else {
            throw WebGizmo.Problem("terminal: \(app.name) would not open it: \((result["stderr"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return app.name
    }
}
