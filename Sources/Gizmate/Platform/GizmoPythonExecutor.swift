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
        try Task.checkCancellation()
        do { try process.run() } catch { throw ToolRunError.launchFailed(error.localizedDescription) }
        let seconds = min(900, max(5, Int(context.operation.execution.config["timeoutSeconds"]?.numberValue ?? 120)))
        let deadline = Date().addingTimeInterval(TimeInterval(seconds))
        while process.isRunning {
            let bytes = (try? logFile.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if Task.isCancelled || Date() > deadline || bytes > 1024 * 1024 {
                await ToolRunner.killTree(process)
                if Task.isCancelled { throw CancellationError() }
                if bytes > 1024 * 1024 { throw GizmoPlatformError.execution("The script exceeded the log limit.") }
                throw ToolRunError.timedOut(seconds: seconds)
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        try Task.checkCancellation()
        let logs = (try? String(contentsOf: logFile, encoding: .utf8)) ?? ""
        guard process.terminationStatus == 0 else {
            throw GizmoPlatformError.execution("Script exited with status \(process.terminationStatus).\n" + String(logs.suffix(4096)))
        }
        let file = try GizmoDisk.regularFile(resultFile, within: [context.workspace], maximumBytes: 4 * 1024 * 1024)
        let response = try GizmoDisk.read(Response.self, from: file)
        return GizmoExecutionResult(outputs: response.outputs, state: response.state, logs: logs)
    }
}
