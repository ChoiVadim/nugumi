import Foundation
import GizmateToolAgentCore

/// Explicitly trusted local execution, using the same uv runtime as existing
/// scripts. A working directory and an environment allowlist are not a sandbox.
enum GizmoPythonExecutor {
    struct Request: Codable {
        let protocolVersion: Int
        let runID: String
        let operationID: String
        let inputs: [String: GizmoValueV2]
        let state: GizmoValueV2?
    }
    struct Response: Codable {
        let outputs: [String: GizmoValueV2]
        let state: GizmoValueV2?
    }

    /// `config.timeoutSeconds`, as `Schemas/gizmo-v2.schema.json` states it.
    /// Staging refuses a value outside the range (tester1 F31: 999999 staged
    /// silently); the clamp keeps a package saved before that check runnable.
    static let defaultTimeoutSeconds = 120
    static let minimumTimeoutSeconds = 5
    static let maximumTimeoutSeconds = 900

    /// A background operation's ceiling: a day. The 900 second one exists
    /// because a foreground run blocks whoever asked for it, and nothing
    /// blocks on a background one, so the only question left is whether work
    /// that has run for a day is work that has hung.
    static let maximumBackgroundTimeoutSeconds = 86_400

    /// `execution.config.background`: the operation is long, so its run is
    /// started and watched rather than waited on.
    static let backgroundKey = "background"

    static func isBackground(_ operation: GizmoOperationV2) -> Bool {
        operation.execution.runtime == .python && operation.execution.config[backgroundKey]?.boolValue == true
    }

    static func maximumTimeoutSeconds(background: Bool) -> Int {
        background ? maximumBackgroundTimeoutSeconds : maximumTimeoutSeconds
    }

    static func timeoutSeconds(_ requested: Double?, background: Bool = false) -> Int {
        guard let requested, requested.isFinite else { return defaultTimeoutSeconds }
        return Int(min(Double(maximumTimeoutSeconds(background: background)), max(Double(minimumTimeoutSeconds), requested)))
    }

    /// Where a long script says how far it has got: it writes
    /// `{"fraction": 0.4, "note": "12 of 30"}` there whenever it likes, and
    /// `runs_inspect` reads it. A file rather than a line on stdout, because
    /// stdout is the run's log and a progress line would be both.
    static let progressFile = "progress.json"

    static func readLogs(_ file: URL) throws -> String {
        let limit = 1024 * 1024
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard try handle.seekToEnd() <= limit else {
            throw GizmoPlatformError.execution("The script exceeded the log limit.")
        }
        try handle.seek(toOffset: 0)
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw GizmoPlatformError.execution("The script exceeded the log limit.") }
        return String(decoding: data, as: UTF8.self)
    }

    /// `environments` is where the script's uv environment lives, by
    /// `GizmoPythonEnvironments.key`: `GizmoPlatform.pythonEnvironments`.
    static func execute(_ context: GizmoExecutionContext, uv: URL, environments: URL, environment runtimeEnvironment: [String: String]? = nil) async throws -> GizmoExecutionResult {
        guard let entry = context.operation.execution.entry else { throw ToolRunError.scriptMissing }
        let code = context.workspace.appendingPathComponent("package", isDirectory: true)
        try FileManager.default.copyItem(at: context.package.directory, to: code)
        let script = try GizmoDisk.packageFile(entry, under: code)
        _ = try GizmoDisk.regularFile(script, within: [code], maximumBytes: 4 * 1024 * 1024)
        let source = try String(contentsOf: script, encoding: .utf8)
        let request = context.workspace.appendingPathComponent("input.json")
        let resultFile = context.workspace.appendingPathComponent("result.json")
        let logFile = context.workspace.appendingPathComponent("execution.log")
        try GizmoDisk.write(Request(protocolVersion: 2, runID: context.runID, operationID: context.operation.id,
                                    inputs: context.inputs, state: context.state?.value), to: request)
        FileManager.default.createFile(atPath: logFile.path, contents: nil)
        let log = try FileHandle(forWritingTo: logFile)
        defer { try? log.close() }
        let inherited = runtimeEnvironment ?? UVBootstrap.environment()
        let names = ["PATH", "HOME", "TMPDIR", "LANG", "LC_ALL", "SSL_CERT_FILE", "UV_CACHE_DIR", "UV_PYTHON_INSTALL_DIR", "UV_PYTHON", "UV_PYTHON_PREFERENCE", "UV_PYTHON_DOWNLOADS", "UV_NO_MODIFY_PATH"]
        var environment = inherited.filter { names.contains($0.key) }
        // The environment is Gizmate's choice, not uv's: uv keys a script's
        // environment on its path, and the path above is this run's alone,
        // so every run made one and none was removed (tester1 round 11 N2).
        // `--active` below makes uv sync and run in this one instead.
        environment["VIRTUAL_ENV"] = environments.appendingPathComponent(GizmoPythonEnvironments.key(script: source)).path
        environment["GIZMO_INPUT_FILE"] = request.path
        environment["GIZMO_RESULT_FILE"] = resultFile.path
        environment["GIZMO_WORKSPACE"] = context.workspace.path
        environment["GIZMO_PROGRESS_FILE"] = context.workspace.appendingPathComponent(progressFile).path
        environment["PYTHONUNBUFFERED"] = "1"
        // Last, and never overriding the runtime's own: a secret named
        // PATH or HOME would otherwise take the script's interpreter
        // with it. The platform has already refused a declared secret
        // with no value, so every name here has one.
        for (name, value) in context.secrets where environment[name] == nil { environment[name] = value }
        let seconds = timeoutSeconds(context.operation.execution.config["timeoutSeconds"]?.numberValue,
                                     background: isBackground(context.operation))
        let deadline = Date().addingTimeInterval(TimeInterval(seconds))
        func launch(_ arguments: [String]) throws -> Process {
            let process = Process()
            process.executableURL = uv
            process.arguments = arguments
            process.currentDirectoryURL = context.workspace
            process.environment = environment
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = log
            process.standardError = log
            try Task.checkCancellation()
            do { try process.run() } catch { throw ToolRunError.launchFailed(error.localizedDescription) }
            return process
        }
        func logBytes() -> Int { ((try? FileManager.default.attributesOfItem(atPath: logFile.path)[.size]) as? NSNumber)?.intValue ?? 0 }
        // Polls from 10 ms up to 100 ms, so a sync that finds everything
        // installed costs its own few milliseconds and not a whole tick.
        func wait(_ process: Process) async throws {
            var interval: UInt64 = 10_000_000
            while process.isRunning {
                let bytes = logBytes()
                if Task.isCancelled || Date() > deadline || bytes > 1024 * 1024 {
                    await ToolRunner.killTree(process)
                    if Task.isCancelled { throw CancellationError() }
                    if bytes > 1024 * 1024 { throw GizmoPlatformError.execution("The script exceeded the log limit.") }
                    throw ToolRunError.timedOut(seconds: seconds)
                }
                try? await Task.sleep(nanoseconds: interval)
                interval = min(interval * 2, 100_000_000)
            }
        }
        // uv's own progress (resolving, downloading, installing the packages
        // the PEP 723 header names) goes to the log but not into the error the
        // person reads: a first run's refusal started with "Downloading
        // pillow-heif (4.1MiB)" above the script's one sentence (tester1
        // round 10 N5). So the environment is installed first, on its own,
        // and the script then runs with uv quiet. uv refuses to sync a script
        // without a header, and such a script has no packages to install.
        let setupStarted = Date()
        if GizmoPythonEnvironments.header(of: source) != nil {
            let sync = try launch(["sync", "--active", "--script", script.path])
            try await wait(sync)
            if sync.terminationStatus != 0 {
                throw GizmoPlatformError.execution("uv could not install what the script's PEP 723 header asks for (uv exited with status \(sync.terminationStatus)).\n" + String(try readLogs(logFile).suffix(4096)).trimmingCharacters(in: .newlines))
            }
        }
        let setup = Date().timeIntervalSince(setupStarted)
        let scriptOutputStart = logBytes()
        let launched = Date()
        // uv hands the script whatever follows its path, so `--active` comes first.
        let process = try launch(["run", "--quiet", "--no-project", "--active", "--script", script.path])
        var stopped: Error?
        do { try await wait(process) } catch { stopped = error }
        // Nothing the script started outlives its run, however it ended.
        await ToolRunner.stopLeftovers(group: process.processIdentifier, workspace: context.workspace, since: launched)
        if let stopped { throw stopped }
        try Task.checkCancellation()
        let logs = try readLogs(logFile)
        let scriptLogs = String(decoding: Data(logs.utf8).dropFirst(scriptOutputStart), as: UTF8.self)
        guard process.terminationStatus == 0 else {
            let installed = setup >= 1 ? "Installing the script's Python environment took \(Int(setup.rounded())) s, and then the script exited with status \(process.terminationStatus).\n" : "Script exited with status \(process.terminationStatus).\n"
            throw GizmoPlatformError.execution(installed + String(scriptLogs.suffix(4096)).trimmingCharacters(in: .newlines))
        }
        guard FileManager.default.fileExists(atPath: resultFile.path) else {
            throw GizmoPlatformError.execution("The script exited 0 without writing GIZMO_RESULT_FILE. Write {\"outputs\": {name: value}} to that path.\n" + String(scriptLogs.suffix(4096)))
        }
        let file = try GizmoDisk.regularFile(resultFile, within: [context.workspace], maximumBytes: 4 * 1024 * 1024)
        let response: Response
        do { response = try GizmoDisk.read(Response.self, from: file) } catch let error as DecodingError {
            throw GizmoPlatformError.execution("GIZMO_RESULT_FILE is not {\"outputs\": {name: value}, \"state\"?: value}: " + GizmoDecodingDiagnostic.message(error) + ".\n" + String(scriptLogs.suffix(4096)))
        } catch {
            throw GizmoPlatformError.execution("GIZMO_RESULT_FILE is not JSON: \(error.localizedDescription)\n" + String(scriptLogs.suffix(4096)))
        }
        return GizmoExecutionResult(outputs: response.outputs, state: response.state, logs: logs)
    }
}
