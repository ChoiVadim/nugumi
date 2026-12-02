import Foundation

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
    """

    static let docs = """
    // Programs that keep running
    spawn(command, {args?, cwd?, env?, onLine?: (line, 'stdout'|'stderr') => void}?): {id, started: Promise, done: Promise<{code}>, write(text), kill(signal?)}
        // zsh -c command with args as "$1"..., output a line at a time; it stops when the gizmo closes (a resident: when Gizmate quits)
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
