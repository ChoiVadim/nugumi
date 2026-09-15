import Combine
import Foundation
import GizmateToolAgentCore

struct GizmoRunScope: Sendable {
    var capabilities: Set<String> = []
    /// nil is a direct user invocation. Agents receive only the artifacts
    /// attached to their conversation or produced by their own calls.
    var artifactIDs: Set<String>? = nil
    var fileRoots: [URL] = []
    var sessionID: String? = nil
    var parentRunID: String? = nil
    var ancestry: [String] = []
    var mayRequestPermission = true
}

struct GizmoExecutionContext: Sendable {
    let package: GizmoPackageSnapshot
    let operation: GizmoOperationV2
    let runID: String
    let inputs: [String: GizmoValueV2]
    let workspace: URL
    let scope: GizmoRunScope
    let state: GizmoStateSnapshot?
}

struct GizmoExecutionResult: Sendable {
    var outputs: [String: GizmoValueV2]
    var state: GizmoValueV2? = nil
    var logs: String = ""
}

struct GizmoAcquiredInput: Sendable {
    let value: GizmoValueV2
    var fileRoots: [URL] = []
}

/// UI, native adapters and the conversational agent share this entry point.
/// Executors cannot skip the input/output contract or artifact publication.
@MainActor
final class GizmoPlatform: ObservableObject {
    typealias Executor = @MainActor (GizmoExecutionContext) async throws -> GizmoExecutionResult
    typealias Permission = @MainActor (GizmoManifestV2, Set<String>) async throws -> Bool
    typealias Acquisition = @MainActor (GizmoPortV2) async throws -> GizmoAcquiredInput

    let packages: GizmoPackageStore
    let artifacts: GizmoArtifactStore
    let runs: GizmoRunStore
    let states: GizmoStateStore
    let root: URL
    @Published private(set) var activeRunIDs: Set<String> = []
    @Published private(set) var logs: [String: String] = [:]
    var authorize: Permission = { _, _ in false }
    /// The concrete bytes distinguish two previews with the same draft revision.
    var authorizePackage: (@MainActor (GizmoPackageSnapshot, Set<String>) async throws -> Bool)?
    /// Only direct UI callers consult saved grants when constructing a scope.
    /// Restricted child scopes never widen themselves from this callback.
    var approvedPackageCapabilities: @MainActor (GizmoPackageSnapshot) -> Set<String> = { _ in [] }
    var acquire: Acquisition = { throw GizmoPlatformError.missingInput($0.name) }
    var promptExecutor: Executor?
    var agentExecutor: Executor?
    var pythonExecutor: Executor?
    var nativeExecutors: [String: Executor] = [:]
    /// Read-only compatibility snapshots. Original ToolRef identities stay
    /// unchanged and editing still occurs in their source store.
    var legacyPackages: [GizmoPackageSnapshot] = []
    var legacyExecutor: Executor?
    private var tasks: [String: Task<GizmoRunV2, Error>] = [:]
    private var subscriptions: Set<AnyCancellable> = []

    init(root: URL) {
        self.root = root
        packages = GizmoPackageStore(root: root)
        artifacts = GizmoArtifactStore(directory: root.appendingPathComponent("Artifacts"))
        runs = GizmoRunStore(directory: root.appendingPathComponent("Runs"))
        states = GizmoStateStore(directory: root.appendingPathComponent("State"))
        for publisher in [packages.objectWillChange, artifacts.objectWillChange, runs.objectWillChange, states.objectWillChange] {
            publisher.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        }
    }

    var catalog: [GizmoManifestV2] {
        let installed = Set(packages.packages.map { $0.manifest.id })
        return packages.packages.map(\.manifest) + legacyPackages.filter { !installed.contains($0.manifest.id) }.map(\.manifest)
    }

    func package(_ id: String, revision: String? = nil) throws -> GizmoPackageSnapshot {
        if packages.packages.contains(where: { $0.manifest.id == id }) {
            return try packages.package(id, revision: revision)
        }
        if let legacy = legacyPackages.first(where: { $0.manifest.id == id }), revision == nil || revision == legacy.manifest.revision { return legacy }
        return try packages.package(id, revision: revision)
    }

    static func appInstanceID(sessionID: String, gizmoID: String, instanceID: String = "default", draftID: String? = nil) -> String {
        // Extra escaped components keep previews disjoint from every installed
        // instance, including explicit names, and from other staged revisions.
        let components = [sessionID, gizmoID, instanceID] + (draftID.map { ["draft", $0] } ?? [])
        return components.map {
            $0.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: ":", with: "%3A")
        }.joined(separator: ":")
    }

    func cancel(_ runID: String) {
        tasks[runID]?.cancel()
        for run in runs.runs where run.parentRunID == runID { cancel(run.id) }
    }

    @discardableResult
    func run(gizmoID: String, operationID: String = "run", inputs: [String: GizmoInputBindingV2] = [:],
             scope: GizmoRunScope = .init(), instanceID: String? = nil, itemID: String? = nil,
             requestID: String = UUID().uuidString, revision: String? = nil,
             draftID: String? = nil) async throws -> GizmoRunV2 {
        let snapshot: GizmoPackageSnapshot
        if let draftID {
            guard let draft = packages.drafts.first(where: { $0.id == draftID }),
                  draft.manifest.id == gizmoID,
                  try GizmoPackageStore.fingerprint(draft.directory) == draft.fingerprint else { throw GizmoPlatformError.immutableRevision }
            snapshot = GizmoPackageSnapshot(manifest: draft.manifest, directory: draft.directory)
        } else { snapshot = try package(gizmoID, revision: revision) }
        guard let operation = snapshot.manifest.operations.first(where: { $0.id == operationID }) else { throw GizmoPlatformError.missingOperation(operationID) }
        guard scope.ancestry.count < 8, !scope.ancestry.contains(gizmoID + ":" + operationID) else {
            throw GizmoPlatformError.execution("This call would recursively run the same gizmo. Choose another operation.")
        }
        guard Set(inputs.keys).isSubset(of: Set(operation.inputs.map(\.name))) else {
            throw GizmoPlatformError.incompatibleInput("unknown input")
        }
        let runID = UUID().uuidString
        var run = GizmoRunV2(id: runID, gizmoID: gizmoID, gizmoRevision: snapshot.manifest.revision,
                             operationID: operationID, inputs: inputs, parentRunID: scope.parentRunID,
                             sessionID: scope.sessionID, requestID: requestID,
                             createdAt: ISO8601DateFormatter().string(from: Date()))
        try runs.put(run)
        // Register intent synchronously before acquisition, permission or task
        // scheduling can suspend this invocation. Execution and CAS share it.
        let state: GizmoStateSnapshot?
        do {
            state = try instanceID.flatMap { id in
                guard let definition = snapshot.manifest.state else { return nil }
                return try states.beginRequest(instanceID: id, itemID: itemID ?? "$app", requestID: requestID, definition: definition)
            }
        } catch {
            run.status = .failed
            run.error = error.localizedDescription
            try? runs.put(run)
            if let draftID { try? packages.recordPreview(draftID, runID: runID, succeeded: false) }
            throw error
        }
        activeRunIDs.insert(runID)
        let task = Task { @MainActor [self] () throws -> GizmoRunV2 in
            do {
                let workspace = try GizmoDisk.ensure(root.appendingPathComponent("Workspaces/" + runID))
                defer { try? FileManager.default.removeItem(at: workspace) }
                var runScope = scope
                var values: [String: GizmoValueV2] = [:]
                var references: [GizmoArtifactReferenceV2] = []
                for port in operation.inputs {
                    var boundArtifact: GizmoArtifactReferenceV2?
                    if let binding = inputs[port.name] {
                        switch binding.kind {
                        case .inline:
                            guard let value = binding.value, binding.artifact == nil else { throw GizmoPlatformError.incompatibleInput(port.name) }
                            values[port.name] = value
                        case .artifact:
                            guard let reference = binding.artifact, binding.value == nil,
                                  runScope.artifactIDs?.contains(reference.id) != false else {
                                throw GizmoPlatformError.permissionRequired("this saved result")
                            }
                            let artifact = try artifacts.artifact(reference)
                            if reference.path.isEmpty {
                                guard Self.compatible(artifact.type, with: port.type), artifact.multiple == port.multiple else {
                                    throw GizmoPlatformError.incompatibleInput(port.name)
                                }
                            }
                            values[port.name] = try artifacts.value(reference)
                            references.append(reference)
                            boundArtifact = reference
                            runScope.fileRoots.append(try artifacts.managedDirectory(reference))
                        }
                    } else if let value = port.defaultValue { values[port.name] = value }
                    else {
                        for provider in port.acquisition {
                            try await permit(["input." + provider], package: snapshot, scope: &runScope)
                            try Task.checkCancellation()
                            run.status = .awaitingInput
                            try runs.put(run)
                            var attempt = port
                            attempt.acquisition = [provider]
                            do {
                                let acquired = try await acquire(attempt)
                                values[port.name] = acquired.value
                                runScope.fileRoots += acquired.fileRoots
                                break
                            } catch GizmoPlatformError.missingInput {
                                // Only an unavailable input permits the next provider.
                                continue
                            }
                        }
                        if values[port.name] == nil, port.required { throw GizmoPlatformError.missingInput(port.name) }
                    }
                    if let value = values[port.name] {
                        do { try value.validate(as: port.type, multiple: port.multiple, schema: port.schema) }
                        catch { throw GizmoPlatformError.incompatibleInput(port.name) }
                        // Inline file paths are permitted only when the user
                        // selected them, or when a scoped parent provided them.
                        try Self.validateFileAccess(value, type: port.type, multiple: port.multiple, roots: runScope.fileRoots)
                        if boundArtifact == nil {
                            let saved = try artifacts.publish(type: port.type, value: value, multiple: port.multiple, schema: port.schema,
                                producer: .init(runID: runID, gizmoID: gizmoID, gizmoRevision: snapshot.manifest.revision,
                                                outputName: "input." + port.name), fileRoots: runScope.fileRoots)
                            let reference = GizmoArtifactReferenceV2(id: saved.id, revision: saved.revision)
                            run.inputs[port.name] = .init(kind: .artifact, artifact: reference)
                            values[port.name] = saved.value
                            references.append(reference)
                            runScope.artifactIDs?.insert(saved.id)
                            runScope.fileRoots.append(try artifacts.managedDirectory(reference))
                        }
                    }
                }
                var required = Set(snapshot.manifest.capabilities + operation.capabilities)
                if operation.execution.runtime == .python { required.insert("execution.trusted-local") }
                if let capability = operation.execution.capability { required.insert(capability) }
                try await permit(required, package: snapshot, scope: &runScope)
                try Task.checkCancellation()
                run.status = .running
                try runs.put(run)
                runScope.parentRunID = runID
                runScope.ancestry.append(gizmoID + ":" + operationID)
                runScope.fileRoots += [workspace, snapshot.directory]
                let context = GizmoExecutionContext(package: snapshot, operation: operation, runID: runID,
                                                     inputs: values, workspace: workspace, scope: runScope, state: state)
                let executor: Executor?
                if legacyPackages.contains(where: { $0.manifest.id == gizmoID }) && !packages.packages.contains(where: { $0.manifest.id == gizmoID }) {
                    executor = legacyExecutor
                } else {
                    switch operation.execution.runtime {
                    case .prompt: executor = promptExecutor
                    case .python: executor = pythonExecutor
                    case .agent: executor = agentExecutor
                    case .native: executor = nativeExecutors[operation.execution.capability ?? ""]
                    }
                }
                guard let executor else { throw GizmoPlatformError.unsupportedCapability(operation.execution.capability ?? operation.execution.runtime.rawValue) }
                let result = try await executor(context)
                try Task.checkCancellation()
                guard Set(result.outputs.keys).isSubset(of: Set(operation.outputs.map(\.name))) else { throw GizmoPlatformError.execution("The tool returned an undeclared output.") }
                // Validate every output before publishing any complete result.
                for port in operation.outputs {
                    guard let value = result.outputs[port.name] else {
                        if port.required { throw GizmoPlatformError.execution("The tool did not produce \(port.name).") }
                        continue
                    }
                    try value.validate(as: port.type, multiple: port.multiple, schema: port.schema)
                }
                for port in operation.outputs {
                    guard let value = result.outputs[port.name] else { continue }
                    let artifact = try artifacts.publish(type: port.type, value: value, multiple: port.multiple, schema: port.schema,
                        producer: .init(runID: runID, gizmoID: gizmoID, gizmoRevision: snapshot.manifest.revision, outputName: port.name),
                        derivedFrom: references, fileRoots: runScope.fileRoots)
                    run.outputs[port.name] = .init(id: artifact.id, revision: artifact.revision)
                    try runs.put(run)
                }
                logs[runID] = String(result.logs.suffix(32_768))
                if let value = result.state {
                    guard let state, let instanceID else { throw GizmoPlatformError.execution("This operation returned app state without an app instance.") }
                    _ = try states.update(instanceID: instanceID, expectedRevision: state.revision, value: value,
                                           itemID: itemID ?? "$app", requestID: requestID, definition: snapshot.manifest.state)
                }
                run.status = .succeeded
                try runs.put(run)
                if let draftID { try packages.recordPreview(draftID, runID: runID, succeeded: true) }
                return run
            } catch {
                run.status = (error is CancellationError || Task.isCancelled) ? .cancelled : .failed
                run.error = run.status == .cancelled ? "Stopped." : error.localizedDescription
                try? runs.put(run)
                if let draftID { try? packages.recordPreview(draftID, runID: runID, succeeded: false) }
                throw error
            }
        }
        tasks[runID] = task
        defer { tasks[runID] = nil; activeRunIDs.remove(runID) }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func permit(_ requested: Set<String>, package: GizmoPackageSnapshot, scope: inout GizmoRunScope) async throws {
        let missing = requested.subtracting(scope.capabilities)
        guard !missing.isEmpty else { return }
        guard scope.mayRequestPermission else { throw GizmoPlatformError.permissionRequired(missing.sorted().joined(separator: ", ")) }
        let allowed: Bool
        if let authorizePackage { allowed = try await authorizePackage(package, missing) }
        else { allowed = try await authorize(package.manifest, missing) }
        guard allowed else { throw GizmoPlatformError.permissionRequired(missing.sorted().joined(separator: ", ")) }
        scope.capabilities.formUnion(missing)
    }

    static func compatible(_ from: GizmoDataTypeV2, with to: GizmoDataTypeV2) -> Bool {
        from == to || ([.text, .markdown].contains(from) && [.text, .markdown].contains(to)) ||
        ([.image, .audio, .video].contains(from) && to == .file)
    }

    static func validateFileAccess(_ value: GizmoValueV2, type: GizmoDataTypeV2, multiple: Bool, roots: [URL]) throws {
        if multiple, let values = value.arrayValue {
            for item in values { try validateFileAccess(item, type: type, multiple: false, roots: roots) }
        } else if [.file, .image, .audio, .video].contains(type), let path = value.objectValue?["path"]?.stringValue {
            _ = try GizmoDisk.regularFile(URL(fileURLWithPath: path), within: roots)
        } else if type == .collection, let items = value.arrayValue {
            for item in items {
                if let typeName = item["type"]?.stringValue, let itemType = GizmoDataTypeV2(rawValue: typeName), let payload = item["value"] {
                    try validateFileAccess(payload, type: itemType, multiple: false, roots: roots)
                }
            }
        } else if type == .table {
            let table = try value.decode(GizmoTableValueV2.self)
            for row in table.rows {
                for column in table.columns {
                    if let cell = row.values[column.name] { try validateFileAccess(cell, type: column.type, multiple: false, roots: roots) }
                }
            }
        }
    }
}
