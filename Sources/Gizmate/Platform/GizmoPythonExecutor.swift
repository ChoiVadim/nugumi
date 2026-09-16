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

    static func timeoutSeconds(_ requested: Double?) -> Int {
        guard let requested, requested.isFinite else { return defaultTimeoutSeconds }
        return Int(min(Double(maximumTimeoutSeconds), max(Double(minimumTimeoutSeconds), requested)))
    }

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

    static func execute(_ context: GizmoExecutionContext, uv: URL, environment runtimeEnvironment: [String: String]? = nil) async throws -> GizmoExecutionResult {
        guard let entry = context.operation.execution.entry else { throw ToolRunError.scriptMissing }
        let code = context.workspace.appendingPathComponent("package", isDirectory: true)
        try FileManager.default.copyItem(at: context.package.directory, to: code)
        let script = try GizmoDisk.packageFile(entry, under: code)
        _ = try GizmoDisk.regularFile(script, within: [code], maximumBytes: 4 * 1024 * 1024)
        let request = context.workspace.appendingPathComponent("input.json")
        let resultFile = context.workspace.appendingPathComponent("result.json")
        let logFile = context.workspace.appendingPathComponent("execution.log")
        try GizmoDisk.write(Request(protocolVersion: 2, runID: context.runID, operationID: context.operation.id,
                                    inputs: context.inputs, state: context.state?.value), to: request)
        FileManager.default.createFile(atPath: logFile.path, contents: nil)
        let log = try FileHandle(forWritingTo: logFile)
        defer { try? log.close() }
        let process = Process()
        process.executableURL = uv
        process.arguments = ["run", "--no-project", "--script", script.path]
        process.currentDirectoryURL = context.workspace
        let source = runtimeEnvironment ?? UVBootstrap.environment()
        let names = ["PATH", "HOME", "TMPDIR", "LANG", "LC_ALL", "SSL_CERT_FILE", "UV_CACHE_DIR", "UV_PYTHON_INSTALL_DIR", "UV_PYTHON", "UV_PYTHON_PREFERENCE", "UV_PYTHON_DOWNLOADS", "UV_NO_MODIFY_PATH"]
        var environment = source.filter { names.contains($0.key) }
        environment["GIZMO_INPUT_FILE"] = request.path
        environment["GIZMO_RESULT_FILE"] = resultFile.path
        environment["GIZMO_WORKSPACE"] = context.workspace.path
        environment["PYTHONUNBUFFERED"] = "1"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = log
        process.standardError = log
        let seconds = timeoutSeconds(context.operation.execution.config["timeoutSeconds"]?.numberValue)
        try Task.checkCancellation()
        let launched = Date()
        do { try process.run() } catch { throw ToolRunError.launchFailed(error.localizedDescription) }
        let deadline = Date().addingTimeInterval(TimeInterval(seconds))
        var stopped: Error?
        while process.isRunning {
            let bytes = ((try? FileManager.default.attributesOfItem(atPath: logFile.path)[.size]) as? NSNumber)?.intValue ?? 0
            if Task.isCancelled || Date() > deadline || bytes > 1024 * 1024 {
                await ToolRunner.killTree(process)
                if Task.isCancelled { stopped = CancellationError() }
                else if bytes > 1024 * 1024 { stopped = GizmoPlatformError.execution("The script exceeded the log limit.") }
                else { stopped = ToolRunError.timedOut(seconds: seconds) }
                break
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        // Nothing the script started outlives its run, however it ended.
        await ToolRunner.stopLeftovers(group: process.processIdentifier, workspace: context.workspace, since: launched)
        if let stopped { throw stopped }
        try Task.checkCancellation()
        let logs = try readLogs(logFile)
        guard process.terminationStatus == 0 else {
            throw GizmoPlatformError.execution("Script exited with status \(process.terminationStatus).\n" + String(logs.suffix(4096)))
        }
        guard FileManager.default.fileExists(atPath: resultFile.path) else {
            throw GizmoPlatformError.execution("The script exited 0 without writing GIZMO_RESULT_FILE. Write {\"outputs\": {name: value}} to that path.\n" + String(logs.suffix(4096)))
        }
        let file = try GizmoDisk.regularFile(resultFile, within: [context.workspace], maximumBytes: 4 * 1024 * 1024)
        let response: Response
        do { response = try GizmoDisk.read(Response.self, from: file) } catch let error as DecodingError {
            throw GizmoPlatformError.execution("GIZMO_RESULT_FILE is not {\"outputs\": {name: value}, \"state\"?: value}: " + GizmoDecodingDiagnostic.message(error) + ".\n" + String(logs.suffix(4096)))
        } catch {
            throw GizmoPlatformError.execution("GIZMO_RESULT_FILE is not JSON: \(error.localizedDescription)\n" + String(logs.suffix(4096)))
        }
        return GizmoExecutionResult(outputs: response.outputs, state: response.state, logs: logs)
    }
}
