import Combine
import CryptoKit
import Foundation
import GizmateToolAgentCore

struct GizmoRunScope: Sendable {
    var capabilities: Set<String> = []
    /// nil is a direct user invocation. An agent receives the artifacts
    /// attached to its session or produced by its own calls, and every one
    /// the person's own runs produced (`isPersonsSession`).
    var artifactIDs: Set<String>? = nil
    var fileRoots: [URL] = []
    /// An agent already has the user's file access, so an inline file value
    /// it sends may name any readable file; the file's directory joins
    /// `fileRoots` when it is checked (tester1 N7). A ring or surface run
    /// keeps the rule that a path must come from the user's own pick.
    var allowsInlineFiles = false
    /// Which invocation this run belongs to — the MCP session, a ring or
    /// shortcut invocation, a surface panel. `delivery.replace` uses it to
    /// find the application whose selection that invocation captured.
    var sessionID: String? = nil
    /// False for a run nobody is watching (a surface's lifecycle refresh): a
    /// capability it lacks is a failure, never an alert.
    var mayRequestPermission = true
    /// A run an agent started over MCP. It answers in the tool reply and asks
    /// the person for nothing: an input the call did not bind fails before
    /// the run starts, where a ring run would read the selection or open a
    /// prompt that no agent can answer (tester1 F24). Consent to a capability
    /// is still the person's to give.
    var headless = false
    /// A run a lifecycle trigger started (onRefresh, onClipboardChange,
    /// onInterval, onTimerEnd): its outputs go to state and its deliveries,
    /// and no artifact is kept unless the output says retain. A countdown's
    /// ticks left 11 artifacts in five minutes, and a tick a second would
    /// leave 86,400 a day (tester1 round 18 D3).
    var lifecycle = false
    /// Acquisition providers the invoker already tried before any Gizmate
    /// window was key, and found nothing. `run` never tries them again: a
    /// second `selection` read behind the progress panel inspects Gizmate
    /// itself, and the consent card it raises first asks about a read that
    /// cannot succeed (tester2 round 3, "Waiting for input…" with an empty
    /// source). The port's next provider is tried at once instead.
    var triedAcquisitions: Set<String> = []
}

struct GizmoExecutionContext: Sendable {
    let package: GizmoPackageSnapshot
    let operation: GizmoOperationV2
    let runID: String
    let inputs: [String: GizmoValueV2]
    let workspace: URL
    let scope: GizmoRunScope
    let state: GizmoStateSnapshot?
    /// The value being delivered is a sensitive output: a clipboard delivery
    /// marks its copy concealed, so clipboard managers skip it.
    var sensitive = false
    /// The gizmo's declared secrets, resolved once by the platform, as a
    /// python run's extra environment. Empty for every other runtime: only a
    /// script is handed an environment.
    var secrets: [String: String] = [:]
}

struct GizmoExecutionResult: Sendable {
    var outputs: [String: GizmoValueV2]
    var state: GizmoValueV2? = nil
    /// A script's stdout and stderr; for a native action, the line saying
    /// what it did ("Opened … in Safari."), which the Ring shows for a tool
    /// that declares no outputs.
    var logs: String = ""
    /// What a delivery action did beyond its outputs, for the run's reply:
    /// the id of the note it saved, the bytes it copied, the path it revealed.
    var receipt: [String: GizmoValueV2] = [:]
    /// Why a delivery action delivered nothing (no installed voice speaks
    /// the text's language), for the run's reply; nil when it delivered.
    var undelivered: String? = nil
    /// What the run did that its outputs do not show: an input cut to the
    /// model's context. The reply carries them as warnings.
    var warnings: [String] = []
}

/// One delivery a run made, or skipped and why. Without it a preview said
/// "succeeded" and nothing over MCP could tell whether the note was saved
/// (tester1 round 6 N8).
struct GizmoDeliveryReceipt: Equatable, Sendable {
    /// The output port the delivery rode on; nil for a native delivery operation.
    var output: String?
    /// clipboard, notes, speak, replace, reveal or calendar.
    var delivery: String
    var delivered: Bool
    var detail: [String: GizmoValueV2] = [:]
    var reason: String? = nil

    /// The reason's first sentence: what the Ring toasts for a delivery
    /// that delivered nothing, the rest being for the agent reading the reply.
    var headline: String? { reason.map(Self.headline) }

    static func headline(of reason: String) -> String { reason.components(separatedBy: ". ").first ?? reason }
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
    let secrets: GizmoSecretStore
    @Published private(set) var activeRunIDs: Set<String> = []
    @Published private(set) var logs: [String: String] = [:]
    /// Every delivery a run made, by run id, in the order it made them.
    private(set) var deliveries: [String: [GizmoDeliveryReceipt]] = [:]
    /// The slot and model each prompt run ran on, by run id, read when the
    /// run started so a slot changed since still answers truthfully.
    private(set) var promptModels: [String: GizmoPromptRunModel] = [:]
    /// What each run did that its outputs do not show, by run id: a prompt's
    /// input cut to its model's context (tester1 round 19 N1).
    private(set) var warnings: [String: [String]] = [:]
    /// What a run that declares no outputs did, by run id: the line the
    /// Ring confirms with, as text, beside what the action recorded (the
    /// url or path and app system.open opened, the app and region
    /// window.place moved, the voice a speak read with). The reply over MCP
    /// carries it; a preview of such a tool answered artifacts: [] and
    /// nothing else (tester1 round 17 N9), and a delivery's no more than its
    /// deliveries entry (round 19 D6).
    private(set) var confirmations: [String: GizmoValueV2] = [:]
    var authorize: Permission = { _, _ in false }
    /// The concrete bytes distinguish two previews with the same draft revision.
    var authorizePackage: (@MainActor (GizmoPackageSnapshot, Set<String>) async throws -> Bool)?
    /// Only direct UI callers consult saved grants when constructing a scope.
    /// Restricted child scopes never widen themselves from this callback.
    var approvedPackageCapabilities: @MainActor (GizmoPackageSnapshot) -> Set<String> = { _ in [] }
    var acquire: Acquisition = { throw GizmoPlatformError.missingInput($0.name) }
    /// Runs of one app instance, one at a time (`GizmoRunLane`); an entry
    /// lives while a run of that instance is in flight or waiting.
    private var lanes: [String: GizmoRunLane] = [:]
    var promptExecutor: Executor?
    var pythonExecutor: Executor?
    var nativeExecutors: [String: Executor] = [:]
    /// Why a native capability or an acquisition cannot be served on this
    /// copy of Gizmate, by name, decided when asked: a usage description this
    /// bundle lacks, a permission the person turned off. nil means available.
    /// capabilities_list says so, and gizmos_stage refuses a native capability
    /// that is unavailable, so a stranger's agent learns before it builds
    /// rather than at its first preview (tester1 round 7, N5).
    var unavailability: [String: () -> String?] = [:]

    func unavailableReason(for name: String) -> String? { unavailability[name]?() }
    /// Read-only compatibility snapshots. Original ToolRef identities stay
    /// unchanged and editing still occurs in their source store.
    var legacyPackages: [GizmoPackageSnapshot] = []
    var legacyExecutor: Executor?
    /// Whether a python operation can run now, and how to ask the person for
    /// the runtime when it cannot. A person's run waits for that card inside
    /// the executor; a headless run does not wait (see `run`).
    var pythonRuntimeReady: @MainActor () -> Bool = { true }
    var requestPythonRuntime: @MainActor () -> Void = {}
    /// The model a prompt operation runs on, by the Settings › Models slot it
    /// names: its id and name, whether it can see an image, and the slot's
    /// thinking level. nil where no model is configured.
    var promptModel: @MainActor (GizmoPromptModelTier) -> GizmoPromptModel? = { _ in nil }
    private var tasks: [String: Task<GizmoRunV2, Error>] = [:]
    private var subscriptions: Set<AnyCancellable> = []

    init(root: URL) {
        self.root = root
        packages = GizmoPackageStore(root: root)
        artifacts = GizmoArtifactStore(directory: root.appendingPathComponent("Artifacts"))
        runs = GizmoRunStore(directory: root.appendingPathComponent("Runs"))
        states = GizmoStateStore(directory: root.appendingPathComponent("State"))
        secrets = GizmoSecretStore(root: root)
        for publisher in [packages.objectWillChange, artifacts.objectWillChange, runs.objectWillChange, states.objectWillChange] {
            publisher.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        }
        packages.didDelete = { [weak self] _ in self?.prunePythonEnvironments() }
        packages.didPurge = { [weak self] id in self?.forget(id) }
        scrubRecordedInputs()
    }

    /// What only a purged gizmo referenced goes with it: the state of its
    /// instances and its draft previews, its run records with the input
    /// files they kept, and the artifacts its runs made that no remaining
    /// run took as input and no remaining artifact was derived from. One
    /// another gizmo took stays: that gizmo's run still names it. Its
    /// python environment went with the delete, so nothing is pruned here.
    /// A script handed a missing key fails inside a third party's error
    /// message, and the person reads that instead of "nobody has given it
    /// the key yet". So the run stops first, and names the call that fixes
    /// it rather than describing the problem.
    static func missingSecrets(_ names: [String], gizmoID: String) -> String {
        let list = names.joined(separator: ", ")
        let one = names.count == 1
        return "This gizmo declares \(one ? "a secret" : "secrets") with no value on this Mac: \(list). "
            + "Set \(one ? "it" : "each") with gizmos_secret {gizmoID: \"\(gizmoID)\", name: \"\(names[0])\", value: \"...\"}, "
            + "then run it again. The value is stored for this gizmo alone and never read back: gizmos_inspect says only whether it is set."
    }

    func forget(_ id: String) {
        secrets.removeAll(for: id)
        for key in states.instanceIDs(prefix: "") where Self.gizmoID(ofInstanceKey: key) == id {
            states.remove(instanceID: key)
        }
        for run in runs.runs where run.gizmoID == id {
            runs.remove(run.id)
            try? FileManager.default.removeItem(at: inputsDirectory(runID: run.id))
        }
        var referenced: Set<String> = []
        for run in runs.runs { referenced.formUnion(run.inputs.values.compactMap { $0.artifact?.id }) }
        for artifact in artifacts.artifacts where artifact.producer.gizmoID != id {
            referenced.formUnion(artifact.derivedFrom.map(\.id))
        }
        for artifact in artifacts.artifacts where artifact.producer.gizmoID == id && !referenced.contains(artifact.id) {
            artifacts.remove(artifact.id)
        }
    }

    /// A lifecycle run stands in for the earlier runs of its operation on
    /// this surface: a resident shows its latest reading, nothing shows the
    /// ones before, so their records and artifacts go (tester1 round 18 D3:
    /// a countdown's ticks left 11 artifacts and as many records in five
    /// minutes, and a tick a second would leave 86,400 a day). An artifact
    /// something else still names, a run's input or another artifact's
    /// derivedFrom, stays, as at purge. An operation with a retained output
    /// keeps every run, and a run still going is nobody's to replace.
    private func replaceEarlierSurfaceRuns(of operationID: String, gizmoID: String, by runID: String) {
        let earlier = runs.runs.filter {
            $0.gizmoID == gizmoID && $0.operationID == operationID && $0.id != runID && $0.sessionID == Self.surfaceSession
                && [.succeeded, .failed, .cancelled].contains($0.status)
        }
        guard !earlier.isEmpty else { return }
        let removed = Set(earlier.map(\.id))
        let orphaned = Set(earlier.flatMap { $0.outputs.values.map(\.id) })
        var referenced: Set<String> = []
        for run in runs.runs where !removed.contains(run.id) { referenced.formUnion(run.inputs.values.compactMap { $0.artifact?.id }) }
        for artifact in artifacts.artifacts where !orphaned.contains(artifact.id) { referenced.formUnion(artifact.derivedFrom.map(\.id)) }
        for id in orphaned.subtracting(referenced) { artifacts.remove(id) }
        for run in earlier {
            runs.remove(run.id)
            try? FileManager.default.removeItem(at: inputsDirectory(runID: run.id))
        }
    }

    /// Records written before a run's inputs were withheld on disk still hold
    /// them: every copy a clipboard watcher saw (tester1 round 8 N1). Each is
    /// rewritten once, as a record written today is; one whose operation can
    /// no longer be found keeps only its file values. A scrubbed record reads
    /// back unchanged, so a later launch writes nothing.
    private func scrubRecordedInputs() {
        var operations: [String: GizmoOperationV2?] = [:]
        runs.rewriteInputs { run in
            let key = run.gizmoID + "\u{0}" + run.gizmoRevision + "\u{0}" + run.operationID
            if operations[key] == nil {
                let manifest = (try? packages.package(run.gizmoID, revision: run.gizmoRevision))?.manifest
                    ?? packages.drafts.first { $0.manifest.id == run.gizmoID && $0.manifest.revision == run.gizmoRevision }?.manifest
                operations[key] = .some(manifest?.operation(id: run.operationID))
            }
            if let operation = operations[key] ?? nil { return Self.recordedInputs(run.inputs, of: operation) }
            return run.inputs.mapValues { binding in
                guard binding.kind == .inline, let value = binding.value, !Self.isNotKept(value), !Self.isFileValue(value) else { return binding }
                return .inline(Self.withheld(value))
            }
        }
    }

    var catalog: [GizmoManifestV2] {
        let installed = Set(packages.packages.map { $0.manifest.id })
        return packages.packages.map(\.manifest) + legacyPackages.filter { !installed.contains($0.manifest.id) }.map(\.manifest)
    }

    func package(_ id: String, revision: String? = nil) throws -> GizmoPackageSnapshot {
        if let stranded = packages.unavailable.first(where: { $0.id == id }) { throw GizmoPlatformError.unavailable(id, reason: stranded.reason) }
        if packages.packages.contains(where: { $0.manifest.id == id }) {
            return try packages.package(id, revision: revision)
        }
        if let legacy = legacyPackages.first(where: { $0.manifest.id == id }), revision == nil || revision == legacy.manifest.revision { return legacy }
        return try packages.package(id, revision: revision)
    }

    /// The session component of every installed gizmo's state key. The ring,
    /// the edges and MCP all read and write the same instance, so "what's in
    /// my clipboard history?" over MCP answers with what the edge shows
    /// (tester1 F16). The name is the storage key the surfaces have used
    /// since app state existed; changing it orphans every saved state.
    static let surfaceSession = "home"

    /// Whether a run was the person's own rather than an agent's: an edge, a
    /// result window or a lifecycle trigger (`surfaceSession`), a ring slot or
    /// a shortcut (`gesture:`), or a legacy surface (`legacy-surface:`). An
    /// agent's run always carries the session it called in on.
    static func isPersonsSession(_ sessionID: String?) -> Bool {
        guard let sessionID else { return false }
        return sessionID == surfaceSession || ["gesture:", "legacy-surface:"].contains { sessionID.hasPrefix($0) }
    }

    /// The state key of an installed gizmo's instance, shared by every caller.
    static func installedInstanceID(gizmoID: String, instanceID: String = "default") -> String {
        appInstanceID(sessionID: surfaceSession, gizmoID: gizmoID, instanceID: instanceID)
    }

    /// The `instanceID` a caller named, given a key from `installedInstanceID`.
    static func instanceName(_ key: String, gizmoID: String) -> String? {
        let prefix = installedInstanceID(gizmoID: gizmoID, instanceID: "")
        guard key.hasPrefix(prefix) else { return nil }
        let name = key.dropFirst(prefix.count)
        guard !name.contains(":") else { return nil }  // a draft preview's key
        return name.replacingOccurrences(of: "%3A", with: ":").replacingOccurrences(of: "%25", with: "%")
    }

    /// The gizmo a state key belongs to, whichever session or draft made it.
    static func gizmoID(ofInstanceKey key: String) -> String? {
        let components = key.split(separator: ":", omittingEmptySubsequences: false)
        guard components.count >= 3 else { return nil }
        return components[1].replacingOccurrences(of: "%3A", with: ":").replacingOccurrences(of: "%25", with: "%")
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
    }

    @discardableResult
    func run(gizmoID: String, operationID: String = "run", inputs: [String: GizmoInputBindingV2] = [:],
             scope: GizmoRunScope = .init(), instanceID: String? = nil, itemID: String? = nil,
             stateTarget: [String]? = nil, requestID: String = UUID().uuidString, revision: String? = nil,
             draftID: String? = nil) async throws -> GizmoRunV2 {
        let snapshot: GizmoPackageSnapshot
        if let draftID {
            guard let draft = packages.drafts.first(where: { $0.id == draftID }) else { throw packages.draftError(draftID) }
            guard draft.manifest.id == gizmoID else { throw GizmoPlatformError.draftOfAnotherGizmo(draftID, gizmoID: draft.manifest.id) }
            guard try GizmoPackageStore.fingerprint(draft.directory) == draft.fingerprint else { throw GizmoPlatformError.immutableRevision }
            snapshot = GizmoPackageSnapshot(manifest: draft.manifest, directory: draft.directory)
        } else { snapshot = try package(gizmoID, revision: revision) }
        guard let operation = snapshot.manifest.operations.first(where: { $0.id == operationID }) else {
            if snapshot.manifest.operations.isEmpty {
                throw GizmoPlatformError.execution("\(gizmoID) declares no operation: it is an app whose views show its state, so there is nothing to run. Read its state with state_read and change it with state_update.")
            }
            let ids = snapshot.manifest.operations.map(\.id).joined(separator: ", ")
            throw GizmoPlatformError.execution("\(gizmoID) has no operation \"\(operationID)\"; its operations are \(ids). Call gizmos_run again with one of them.")
        }
        let declared = operation.inputs.map(\.name)
        if let unknown = inputs.keys.sorted().first(where: { !declared.contains($0) }) {
            let names = declared.isEmpty ? "it has no inputs" : "its inputs are " + declared.joined(separator: ", ")
            throw GizmoPlatformError.execution("operation \"\(operationID)\" of \(gizmoID) has no input \"\(unknown)\"; \(names). Call gizmos_run again with those names.")
        }
        if scope.headless, case let unbound = operation.inputs.filter({ inputs[$0.name] == nil && $0.defaultValue == nil && $0.required && !Self.acquiresHeadless($0) }),
           !unbound.isEmpty {
            throw GizmoPlatformError.execution(Self.unboundInputsMessage(unbound, operationID: operationID, gizmoID: gizmoID))
        }
        try checkPromptModelSees(operation)
        // The one card an agent's run can still meet. It is shown, never waited
        // on: a call that waits on the person is a hang from outside (tester1 N9).
        if scope.headless, operation.execution.runtime == .python, !pythonRuntimeReady() {
            requestPythonRuntime()
            throw GizmoPlatformError.execution(Self.pythonRuntimeWaitMessage)
        }
        let runID = UUID().uuidString
        var run = GizmoRunV2(id: runID, gizmoID: gizmoID, gizmoRevision: snapshot.manifest.revision,
                             operationID: operationID, inputs: inputs, sessionID: scope.sessionID, requestID: requestID,
                             createdAt: ISO8601DateFormatter().string(from: Date()))
        // Every write of this run's record, from the first: the result window
        // runs again from the record in memory, and disk never holds the value.
        runs.recordInputs[runID] = { Self.recordedInputs($0, of: operation) }
        defer { runs.recordInputs[runID] = nil }
        try runs.put(run)
        // Runs of one app instance go one at a time, in arrival order, whichever
        // trigger, button or agent started them. Two that overlapped both read
        // one revision and the second write was refused (tester1 round 9, N1).
        // Waiting here, before the intent is registered, keeps the request map
        // in that order too.
        let lane = instanceID.map { lanes[$0] ?? GizmoRunLane() }
        if let instanceID, let lane {
            lanes[instanceID] = lane
            await lane.enter()
        }
        defer {
            if let instanceID, let lane {
                lane.leave()
                if lane.isIdle { lanes[instanceID] = nil }
            }
        }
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
                            // One value into a multiple port is a list of one, as one
                            // artifact is: a single file object was refused three
                            // times with "expects an array" (tester1 round 6 N6).
                            values[port.name] = port.multiple && value.arrayValue == nil ? .array([value]) : value
                        case .artifact:
                            guard let reference = binding.artifact, binding.value == nil else { throw GizmoPlatformError.incompatibleInput(port.name) }
                            // Existence before permission: "allow this" for an id
                            // that does not exist sent tester1 after a grant (F25).
                            let artifact = try artifacts.artifact(reference)
                            guard runScope.artifactIDs?.contains(reference.id) != false else {
                                throw GizmoPlatformError.execution("input \"\(port.name)\": artifact \(reference.id) was made by another agent's session, and this session was not given it. artifacts_list names the ones this session can use.")
                            }
                            var value = try artifacts.value(reference)
                            if reference.path.isEmpty {
                                // One image may feed a multiple file port as a list of one (N11).
                                guard Self.compatible(artifact.type, with: port.type), !(artifact.multiple && !port.multiple) else {
                                    throw GizmoPlatformError.execution("input \"\(port.name)\" of operation \"\(operationID)\" expects \(Self.portType(port)); artifact \(reference.id) is \(artifact.multiple ? "an array of " : "")\(artifact.type.rawValue)\(artifact.multiple ? " values" : ""). Call gizmos_run again with a matching value.")
                                }
                                // Whole and of its own type, the artifact's file values
                                // went through the import that sets isDirectory.
                                runScope.fileRoots += Self.keptFolders(in: value, type: artifact.type, multiple: artifact.multiple)
                                if port.multiple, !artifact.multiple { value = .array([value]) }
                            }
                            values[port.name] = value
                            references.append(reference)
                            boundArtifact = reference
                            runScope.fileRoots.append(try artifacts.managedDirectory(reference))
                        }
                    } else if let value = port.defaultValue { values[port.name] = value }
                    else {
                        // A headless run acquires only what asks nobody; its other required inputs were checked above.
                        for provider in port.acquisition where (!runScope.headless || Self.headlessAcquisitions.contains(provider)) && !runScope.triedAcquisitions.contains(provider) {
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
                        catch let error as GizmoProtocolErrorV2 {
                            // What the caller sent, not the list of one it was wrapped in.
                            let sent = inputs[port.name]?.value.flatMap { $0.arrayValue == nil && port.multiple ? $0 : nil }
                            let path = sent != nil && error.path.hasPrefix("$[0]") ? "$" + error.path.dropFirst(4) : error.path
                            throw GizmoPlatformError.execution("input \"\(port.name)\" of operation \"\(operationID)\" expects \(Self.portType(port)); got \((sent ?? value).kindName) \((sent ?? value).platformPreview)\(path == "$" ? "" : " (\(path): \(error.message))"). Call gizmos_run again with \(port.multiple ? "an array of \(port.type.rawValue) values" : "a \(port.type.rawValue) value").")
                        }
                        if let folder = Self.fileEntries(in: value, type: port.type, multiple: port.multiple)
                            .first(where: { $0.type != .file && GizmoDisk.isFolder($0.url) }) {
                            throw GizmoPlatformError.execution("input \"\(port.name)\": \"\(folder.url.path)\" is a folder, and only a file input takes a folder; this one takes \(folder.type.rawValue) files. Pass a file inside it, or declare the input as type file.")
                        }
                        // Inline file paths are permitted when the user selected
                        // them, a scoped parent provided them, or an agent with the
                        // user's file access named them (`allowsInlineFiles`).
                        if runScope.allowsInlineFiles, boundArtifact == nil {
                            for url in Self.filePaths(in: value, type: port.type, multiple: port.multiple) {
                                guard FileManager.default.fileExists(atPath: url.path),
                                      FileManager.default.isReadableFile(atPath: url.path) else {
                                    throw GizmoPlatformError.execution("input \"\(port.name)\": \"\(url.path)\" is not a readable file. Pass an existing file's absolute path, or an artifact from artifacts_list.")
                                }
                                runScope.fileRoots.append(url.deletingLastPathComponent())
                            }
                        }
                        do { try Self.validateFileAccess(value, type: port.type, multiple: port.multiple, roots: runScope.fileRoots) }
                        catch GizmoPlatformError.fileOutsideRun {
                            throw GizmoPlatformError.execution("input \"\(port.name)\" names a file this run may not read. A path must come from the user's own pick (files, screenshot) or an artifact from artifacts_list.")
                        }
                        // By what the file holds, not what it is called: a
                        // notes.txt passed as an image reached the script as
                        // one (tester1 round 15 N4).
                        if let notImage = Self.fileEntries(in: value, type: port.type, multiple: port.multiple)
                            .first(where: { $0.type == .image && GizmoImageInputs.holdsImage($0.url) == false }) {
                            throw GizmoPlatformError.execution("input \"\(port.name)\": \"\(notImage.url.path)\" is not an image: what it holds is none of \(GizmoImageInputs.formatNames), whatever its name says. Pass an image in one of those formats, or declare the input as type file.")
                        }
                        if boundArtifact == nil, !Self.keepsInput(port, of: operation) {
                            // Not an artifact: an artifact is an output, and an
                            // input artifact was listed to and readable by every
                            // agent on the session (tester1 F36). A file is still
                            // copied, beside the run rather than in the artifact
                            // store, because a script may keep its path in state
                            // (Reading Inbox does) and the result window runs it
                            // again; the run record holds the copy's value inline.
                            let directory = inputsDirectory(runID: runID).appendingPathComponent(port.name, isDirectory: true)
                            // A run again from the result window passes copies already kept.
                            let kept = Self.filePaths(in: value, type: port.type, multiple: port.multiple).allSatisfy { $0.path.hasPrefix(inputsRoot.path + "/") } ? value
                                : try GizmoArtifactStore.importFiles(value, type: port.type, multiple: port.multiple,
                                    pending: directory, final: directory, fileRoots: runScope.fileRoots, recordingOriginalPaths: true)
                            run.inputs[port.name] = .inline(kept)
                            values[port.name] = kept
                            runScope.fileRoots.append(directory)
                        } else if boundArtifact == nil {
                            let saved = try artifacts.publish(type: port.type, value: value, multiple: port.multiple, schema: port.schema,
                                producer: .init(runID: runID, gizmoID: gizmoID, gizmoRevision: snapshot.manifest.revision,
                                                outputName: "input." + port.name), fileRoots: runScope.fileRoots, recordingOriginalPaths: true)
                            let reference = GizmoArtifactReferenceV2(id: saved.id, revision: saved.revision)
                            run.inputs[port.name] = .init(kind: .artifact, artifact: reference)
                            values[port.name] = saved.value
                            references.append(reference)
                            runScope.artifactIDs?.insert(saved.id)
                            runScope.fileRoots.append(try artifacts.managedDirectory(reference))
                        }
                    }
                }
                let required = Set(snapshot.manifest.capabilities).union(Self.executionCapabilities(operation))
                try await permit(required, package: snapshot, scope: &runScope)
                try Task.checkCancellation()
                run.status = .running
                try runs.put(run)
                runScope.fileRoots += [workspace, snapshot.directory]
                var context = GizmoExecutionContext(package: snapshot, operation: operation, runID: runID,
                                                     inputs: values, workspace: workspace, scope: runScope, state: state)
                if operation.execution.runtime == .python {
                    let missing = secrets.missing(snapshot.manifest)
                    guard missing.isEmpty else {
                        throw GizmoPlatformError.execution(Self.missingSecrets(missing, gizmoID: gizmoID))
                    }
                    context.secrets = secrets.environment(snapshot.manifest)
                }
                let executor: Executor?
                if legacyPackages.contains(where: { $0.manifest.id == gizmoID }) && !packages.packages.contains(where: { $0.manifest.id == gizmoID }) {
                    executor = legacyExecutor
                } else if let capability = operation.execution.capability, Self.skipsDelivery(capability, scope: runScope) {
                    executor = { context in
                        if let marks = context.inputs["marks"] {
                            return .init(outputs: ["marks": marks], logs: Self.receipt(capability, output: nil, result: nil, scope: runScope).reason ?? "")
                        }
                        var skipped = GizmoNativeExecutors.delivered(try GizmoNativeExecutors.deliveryText(context), context: context)
                        skipped.logs = Self.receipt(capability, output: nil, result: nil, scope: runScope).reason ?? ""
                        return skipped
                    }
                } else {
                    switch operation.execution.runtime {
                    case .prompt:
                        executor = promptExecutor
                        let tier = GizmoPromptModelTier.tier(of: operation)
                        promptModels[runID] = .init(slot: tier, model: promptModel(tier))
                    case .python: executor = pythonExecutor
                    case .native: executor = nativeExecutors[operation.execution.capability ?? ""]
                    }
                }
                guard let executor else { throw GizmoPlatformError.unsupportedCapability(operation.execution.capability ?? operation.execution.runtime.rawValue) }
                let result = try await executor(context)
                try Task.checkCancellation()
                var receipts: [GizmoDeliveryReceipt] = []
                if operation.execution.runtime == .native, let capability = operation.execution.capability, capability.hasPrefix("delivery.") {
                    receipts.append(Self.receipt(capability, output: nil, result: result, scope: runScope))
                }
                let declaredOutputs = operation.outputs.map(\.name)
                // A native capability's executor is host code and emits the
                // capability's whole port set; the manifest chose a subset of
                // it at stage time ("declare any subset of its outputs, none
                // is fine"), so the selection is applied here rather than asked
                // of every executor — an OCR gizmo declaring `text` alone
                // failed every run before this (tester1 N1). A prompt or
                // python tool's outputs are its own, and one it did not declare
                // is its bug, named below.
                var produced = result.outputs
                if operation.execution.runtime == .native {
                    produced = produced.filter { declaredOutputs.contains($0.key) }
                }
                if let undeclared = produced.keys.sorted().first(where: { !declaredOutputs.contains($0) }) {
                    throw GizmoPlatformError.execution("The tool returned an output \"\(undeclared)\" that operation \"\(operationID)\" does not declare; its outputs are \(declaredOutputs.joined(separator: ", ")).")
                }
                // Validate every output before publishing any complete result.
                for port in operation.outputs {
                    guard let value = produced[port.name] else {
                        if port.required { throw GizmoPlatformError.execution("The tool did not produce \(port.name).") }
                        continue
                    }
                    do { try value.validate(as: port.type, multiple: port.multiple, schema: port.schema) }
                    catch let error as GizmoProtocolErrorV2 {
                        // The tool's result, not the caller's input: say which
                        // output, what it should be, and what came back (tester1 F27).
                        throw GizmoPlatformError.execution("outputs.\(port.name)\(error.path.dropFirst()): \(error.message). Operation \"\(operationID)\" declares \(port.name) as \(Self.portType(port)); the tool returned \(value.platformPreview).")
                    }
                }
                for port in operation.outputs {
                    guard let value = produced[port.name] else { continue }
                    // A sensitive output (a password, a token) is delivered
                    // below and kept nowhere: no artifact, nothing in the
                    // run's record, nothing a view could bind (tester1 round
                    // 12 N3: a generated password stayed as a plaintext
                    // artifact every connected agent could list).
                    if port.sensitive { continue }
                    // A lifecycle run leaves nothing behind (tester1 round
                    // 18 D3): an output nothing binds goes to state and its
                    // deliveries only, and one a view binds is kept as the
                    // latest run's artifact alone, the earlier surface runs
                    // of this operation replaced once this one succeeds.
                    // retain keeps every run.
                    if scope.lifecycle, !port.retain, !snapshot.manifest.binds(output: port.name, of: operationID) { continue }
                    let artifact: GizmoArtifactV2
                    do {
                        artifact = try artifacts.publish(type: port.type, value: value, multiple: port.multiple, schema: port.schema,
                            producer: .init(runID: runID, gizmoID: gizmoID, gizmoRevision: snapshot.manifest.revision, outputName: port.name),
                            derivedFrom: references, fileRoots: runScope.fileRoots)
                    } catch GizmoPlatformError.fileOutsideRun {
                        // Which output, which file and what to do, not "the
                        // result file is outside this run's allowed files"
                        // (tester1 round 8 N6).
                        let paths = Self.filePaths(in: value, type: port.type, multiple: port.multiple)
                        let outside = paths.first { url in
                            !runScope.fileRoots.contains { GizmoDisk.contained(url.resolvingSymlinksInPath().standardizedFileURL, in: $0) }
                        } ?? paths.first
                        throw GizmoPlatformError.execution("output \"\(port.name)\" of operation \"\(operationID)\" is a file at \(outside?.path ?? "a path"), outside this run's workspace, so Gizmate cannot keep it as the output. Create an output file under GIZMO_WORKSPACE and return that path. A file made for the person somewhere else (their Desktop) stays where the script wrote it; return its path in a text output instead.")
                    }
                    run.outputs[port.name] = .init(id: artifact.id, revision: artifact.revision)
                    try runs.put(run)
                }
                logs[runID] = String(result.logs.suffix(32_768))
                if !result.warnings.isEmpty { warnings[runID] = result.warnings }
                if operation.outputs.isEmpty, operation.execution.capability != GizmoComponentCatalog.legacyCapability {
                    var confirmation = result.receipt
                    confirmation["text"] = .string(Self.actionConfirmationLine(name: snapshot.manifest.name,
                                                                               logs: operation.execution.runtime == .native ? result.logs : nil))
                    confirmations[runID] = .object(confirmation)
                }
                // The run's one state write, inside the instance's lane, on the
                // revision this run read: what the operation returned, then a
                // state action's target set to its single output. The surface
                // used to write the target itself on the revision it held when
                // the button was pressed, so a tick that ran in between made
                // that write stale (tester1 round 9, N1).
                var next = result.state
                if let stateTarget {
                    guard let state else { throw GizmoPlatformError.execution("This action targets app state without an app instance.") }
                    guard produced.count == 1, let (name, value) = produced.first else {
                        throw GizmoPlatformError.execution("A state action must select one output. Return a single value or update state in the operation.")
                    }
                    if operation.output(named: name)?.sensitive == true {
                        throw GizmoPlatformError.execution("Output \"\(name)\" of operation \"\(operationID)\" is sensitive, so a state action cannot set it into state: it goes where its delivery says and nowhere else.")
                    }
                    next = try GizmoValuePath.setting(next ?? state.value, path: stateTarget, to: value)
                }
                if let next {
                    guard let state, let instanceID else { throw GizmoPlatformError.execution("This operation returned app state without an app instance.") }
                    // The operation wrote this state, not a state_update, so a
                    // wrong shape names the operation and where its state comes
                    // from (tester1 round 10 N2).
                    let wrote = stateTarget == nil ? "Operation \"\(operationID)\" returned state"
                        : "Operation \"\(operationID)\"'s output, set into state by the action that ran it, left state"
                    func remedy(_ shape: String) -> String {
                        guard stateTarget == nil else { return "Return an output \(shape)" }
                        return "Return state \(shape) from " + (operation.execution.runtime == .python ? "the script" : "the operation")
                    }
                    do {
                        _ = try states.update(instanceID: instanceID, expectedRevision: state.revision, value: next,
                                               itemID: itemID ?? "$app", requestID: requestID, definition: snapshot.manifest.state)
                    } catch GizmoPlatformError.staleState, GizmoPlatformError.staleStateRevision {
                        // An agent's state_update during the run is ordered by no
                        // lane. The store's item message promises a kept result;
                        // a run's state is not kept anywhere, so say what is
                        // (tester1 round 9, N1: a failed record with no state).
                        let current = (try? states.state(instanceID: instanceID, definition: snapshot.manifest.state).revision) ?? state.revision
                        throw GizmoPlatformError.stateNotWritten(read: state.revision, current: current)
                    } catch GizmoPlatformError.stateShape(let path, let expected, let found) {
                        throw GizmoPlatformError.execution("\(wrote)\(path.dropFirst()) as \(found) where the app's state expects \(expected). \(remedy("in that shape")), or declare state.schema for the shape it returns.")
                    } catch let error as GizmoProtocolErrorV2 where snapshot.manifest.state?.schema != nil {
                        throw GizmoPlatformError.execution("\(wrote) that does not match the app's state.schema: state\(error.path.dropFirst()): \(error.message). \(remedy("that matches state.schema")).")
                    }
                }
                // An output's delivery is the same native action a delivery
                // operation runs, on this run's own text: "translate and copy"
                // is one run (tester1 round 3 F1).
                for port in operation.outputs {
                    guard let delivery = port.delivery, var value = produced[port.name] else { continue }
                    // A file output is delivered from where Gizmate keeps it:
                    // the workspace it was written to is gone once the run
                    // ends, and a text path is the person's own place, shown
                    // as is. The action reads the kept copy, so its directory
                    // joins the roots.
                    if ![.text, .markdown].contains(port.type), let reference = run.outputs[port.name], let kept = try? artifacts.value(reference) {
                        value = kept
                        if let directory = try? artifacts.managedDirectory(reference) { runScope.fileRoots.append(directory) }
                    }
                    let capability = Self.capability(of: delivery)
                    // An output of no text delivers nothing: the artifact is
                    // kept, nothing lands in Notes or on the clipboard, and
                    // the reply says why. Told to answer with nothing off a
                    // browser, a page summary saved an empty note, delivered:
                    // true (tester1 round 19 N2); this is how a prompt
                    // declines a run.
                    if Self.isEmptyText(value, type: port.type) {
                        receipts.append(Self.receipt(capability, output: port.name, result: nil, scope: runScope,
                                                     undelivered: Self.emptyOutputReason(port.name, delivery: delivery)))
                        continue
                    }
                    guard !Self.skipsDelivery(capability, scope: runScope) else {
                        receipts.append(Self.receipt(capability, output: port.name, result: nil, scope: runScope))
                        continue
                    }
                    guard let deliver = nativeExecutors[capability] else { throw GizmoPlatformError.unsupportedCapability(capability) }
                    try Task.checkCancellation()
                    // Under the action's own input name: text for the text deliveries, event for calendar.
                    let input = GizmoComponentCatalog.nativeCapabilities[capability]?.inputs.first?.name ?? "text"
                    var ports: [GizmoPortV2] = [.init(name: input, type: port.type)]
                    var inputs = [input: value]
                    // annotate draws over the screen the run captured, its image input's own.
                    if delivery == .annotate, let screen = operation.inputs.first(where: { $0.type == .image && !Set($0.acquisition).isDisjoint(with: GizmoComponentCatalog.annotatedScreens) }),
                       let shot = context.inputs[screen.name] {
                        ports.append(.init(name: "image", type: .image))
                        inputs["image"] = shot
                    }
                    let action = GizmoOperationV2(id: operation.id, inputs: ports,
                                                  execution: .init(runtime: .native, capability: capability))
                    let delivered = try await deliver(.init(package: snapshot, operation: action, runID: runID, inputs: inputs,
                                                            workspace: workspace, scope: runScope, state: nil, sensitive: port.sensitive))
                    receipts.append(Self.receipt(capability, output: port.name, result: delivered, scope: runScope))
                }
                if !receipts.isEmpty { deliveries[runID] = receipts }
                run.status = .succeeded
                try runs.put(run)
                if scope.lifecycle, !operation.outputs.contains(where: \.retain) { replaceEarlierSurfaceRuns(of: operationID, gizmoID: gizmoID, by: runID) }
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
        // A background operation's run outlives the call that started it, so
        // the caller is handed the queued record and watches it with
        // runs_inspect. The bookkeeping this function's defer would do is
        // done by a watcher instead, since there is nobody here to do it.
        if GizmoPythonExecutor.isBackground(operation) {
            Task { @MainActor [weak self] in
                _ = try? await task.value
                self?.tasks[runID] = nil
                self?.activeRunIDs.remove(runID)
            }
            return run
        }
        defer { tasks[runID] = nil; activeRunIDs.remove(runID) }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    /// How far a running background script says it has got, or nil when it
    /// has not said. It writes the file itself, whenever it likes, so a run
    /// that reports nothing is a run with no progress rather than an error.
    /// The workspace goes when the run ends, which is also when the progress
    /// stops being the interesting thing about it.
    func progress(of runID: String) -> GizmoValueV2? {
        let file = root.appendingPathComponent("Workspaces/" + runID)
            .appendingPathComponent(GizmoPythonExecutor.progressFile)
        guard let data = try? Data(contentsOf: file),
              let value = try? JSONDecoder().decode(GizmoValueV2.self, from: data) else { return nil }
        return value
    }

    /// Whether this run is still going in this process. A run the store calls
    /// running that nothing is working on is a run a restart interrupted.
    func isRunning(_ runID: String) -> Bool { tasks[runID] != nil }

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

    /// Where runs keep input files that are not artifacts, one folder a run.
    var inputsRoot: URL { root.appendingPathComponent("Inputs", isDirectory: true) }

    func inputsDirectory(runID: String) -> URL {
        inputsRoot.appendingPathComponent(GizmoDisk.key(runID), isDirectory: true)
    }

    /// What shipped under a bundled id, if anything did.
    func shippedOriginal(of id: String) -> GizmoShippedOriginal? {
        if let revision = GizmoExamples.shippedRevisions[id] { return .revision(revision) }
        if legacyPackages.contains(where: { $0.manifest.id == id && $0.manifest.origin == .bundled }) { return .compatibility }
        return nil
    }

    /// Whether a run keeps what this input received as an artifact: when the
    /// port says `retain`, and always for the compatibility executor, whose
    /// annotate delivery reads its screenshot back from that artifact and
    /// whose packages predate the declaration.
    static func keepsInput(_ port: GizmoPortV2, of operation: GizmoOperationV2) -> Bool {
        port.retain || operation.execution.capability == GizmoComponentCatalog.legacyCapability
    }

    /// What a run's record on disk holds for an input the gizmo does not
    /// keep: its size and SHA-256, never the value. Every copy a clipboard
    /// watcher saw, a password included, was written to `Runs/` and shown back
    /// in the resident's window, whatever the gizmo itself kept (tester1
    /// round 8 N1). A file input stays a path to its copy under
    /// `Inputs/<run>`, which a script may keep in state and a result window
    /// runs again.
    static func recorded(_ value: GizmoValueV2, port: GizmoPortV2) -> GizmoValueV2 {
        guard ![.file, .image, .audio, .video].contains(port.type), !isNotKept(value) else { return value }
        return withheld(value)
    }

    static func withheld(_ value: GizmoValueV2) -> GizmoValueV2 {
        let bytes = value.stringValue.map { Data($0.utf8) } ?? (try? JSONEncoder().encode(value)) ?? Data()
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        return .object(["notKept": .object(["bytes": .number(Double(bytes.count)), "sha256": .string(digest)])])
    }

    /// A file value or a list of them: `{path, …}`.
    static func isFileValue(_ value: GizmoValueV2) -> Bool {
        if let items = value.arrayValue { return !items.isEmpty && items.allSatisfy(isFileValue) }
        return value["path"]?.stringValue != nil
    }

    static func isNotKept(_ value: GizmoValueV2?) -> Bool {
        value?.objectValue?.keys.elementsEqual(["notKept"]) == true
    }

    /// A run's inputs as its record on disk holds them: inline inputs the
    /// gizmo does not keep as their size and hash. A kept one is published as
    /// an artifact once the run reaches it, and an artifact binding names
    /// only its id.
    static func recordedInputs(_ inputs: [String: GizmoInputBindingV2], of operation: GizmoOperationV2) -> [String: GizmoInputBindingV2] {
        inputs.reduce(into: [:]) { recorded, entry in
            guard entry.value.kind == .inline, let value = entry.value.value, let port = operation.input(named: entry.key),
                  !keepsInput(port, of: operation) else { recorded[entry.key] = entry.value; return }
            recorded[entry.key] = .inline(Self.recorded(value, port: port))
        }
    }

    /// Everything a package can ask consent for, across every operation:
    /// what `run` permits piecemeal as it reaches each one, listed up front
    /// so a caller that already holds consent can record it once.
    static func requestedCapabilities(_ manifest: GizmoManifestV2) -> Set<String> {
        var requested = Set(manifest.capabilities)
        for operation in manifest.operations {
            requested.formUnion(executionCapabilities(operation))
            for port in operation.inputs { requested.formUnion(port.acquisition.map { "input." + $0 }) }
        }
        return requested
    }

    /// What running one operation asks consent for, before its inputs'
    /// acquisitions: its declarations, its runtime, and where its outputs go.
    static func executionCapabilities(_ operation: GizmoOperationV2) -> Set<String> {
        var capabilities = Set(operation.capabilities)
        if operation.execution.runtime == .python { capabilities.insert("execution.trusted-local") }
        if let capability = operation.execution.capability { capabilities.insert(capability) }
        capabilities.formUnion(operation.outputs.compactMap { $0.delivery.map(Self.capability(of:)) })
        return capabilities
    }

    /// The native action that performs an output's delivery.
    /// The native action an output's delivery runs; calendar is the one
    /// whose action lives outside the delivery.* names.
    nonisolated static func capability(of delivery: GizmoDeliveryV2) -> String {
        delivery == .calendar ? "calendar.createEvent" : "delivery." + delivery.rawValue
    }

    /// The delivery a native capability serves, if one does.
    nonisolated static func delivery(of capability: String) -> GizmoDeliveryV2? {
        GizmoDeliveryV2.allCases.first { Self.capability(of: $0) == capability }
    }

    /// The line a run with no outputs is confirmed with: the one its native
    /// action logged (Opened https://example.com/ in Safari., Spoke 12 words
    /// in French with Thomas.), or the gizmo's name and done when it logged
    /// nothing or is a script, whose stdout is its logs. The Ring toasts it
    /// and the reply over MCP carries it, so both say the same thing.
    static func actionConfirmationLine(name: String, logs: String?) -> String {
        let line = (logs ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? "\(name) — done" : line
    }

    /// A run over MCP has no selection of its own to type over, so a replace
    /// is skipped there and the rest of the run stands: otherwise no preview
    /// of a replace gizmo could succeed, and none could be activated.
    /// annotate is skipped there too: a run over MCP shows nothing on the
    /// person's screen, and its marks are in the reply.
    static func skipsDelivery(_ capability: String, scope: GizmoRunScope) -> Bool {
        scope.headless && [Self.capability(of: .replace), Self.capability(of: .annotate)].contains(capability)
    }

    /// An output of no text, or only whitespace: nothing to deliver.
    nonisolated static func isEmptyText(_ value: GizmoValueV2, type: GizmoDataTypeV2) -> Bool {
        guard type == .text || type == .markdown, let text = value.stringValue else { return false }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Why an empty output's delivery was skipped: the first sentence is the
    /// Ring's toast, the second tells the agent this is a prompt's way out.
    nonisolated static func emptyOutputReason(_ output: String, delivery: GizmoDeliveryV2) -> String {
        "empty output: \"\(output)\" held no text, so its \(delivery.rawValue) delivery was skipped. A prompt that answers with nothing declines its run this way."
    }

    /// What a delivery did, from its action's result; a skipped replace says
    /// why, and what the Ring would have done instead, and `undelivered` is
    /// the reason a delivery the platform did not run (an empty output)
    /// gives, as the result's is the reason its action delivered nothing.
    static func receipt(_ capability: String, output: String?, result: GizmoExecutionResult?, scope: GizmoRunScope,
                        undelivered: String? = nil) -> GizmoDeliveryReceipt {
        let name = delivery(of: capability)?.rawValue ?? String(capability.dropFirst("delivery.".count))
        if let reason = undelivered ?? result?.undelivered {
            return .init(output: output, delivery: name, delivered: false, detail: result?.receipt ?? [:], reason: reason)
        }
        guard !skipsDelivery(capability, scope: scope) else {
            let what = output == nil ? "this operation" : "this output"
            let reason = capability == Self.capability(of: .annotate)
                ? "A run over MCP shows nothing on the person's screen; the marks are in this reply. From the Ring or a shortcut \(what) draws them over the screen the run captured."
                : "A run over MCP has no selection to type over. From the Ring or a shortcut \(what) replaces the selection the run started from."
            return .init(output: output, delivery: name, delivered: false, reason: reason)
        }
        return .init(output: output, delivery: name, delivered: true, detail: result?.receipt ?? [:])
    }

    /// A prompt handed a picture on a model that cannot see one answers
    /// confidently about nothing, so an image input on a blind model is
    /// refused when the draft is staged, and again when a run starts after
    /// the model changed. `staging` picks the call the message ends with.
    func checkPromptModelSees(_ operation: GizmoOperationV2, staging: Bool = false) throws {
        guard operation.execution.runtime == .prompt, let port = operation.inputs.first(where: { $0.type == .image }) else { return }
        let tier = GizmoPromptModelTier.tier(of: operation)
        guard let model = promptModel(tier), !model.seesImages else { return }
        let elsewhere = tier == .standard ? "" : ", or set execution.config.model to standard, whose model can see"
        throw GizmoPlatformError.execution("operation \"\(operation.id)\" sends image input \"\(port.name)\" to the model, and this prompt runs on \(model.name), the \(tier.rawValue) slot's model, which cannot see images. "
            + "Choose a vision model for that slot: settings_inspect lists models under options.models with vision true, and settings_apply sets models.\(tier.settingsKey) to one (the person can also pick it in Settings › Models › \(tier.pageName))\(elsewhere). "
            + (staging ? "Then call gizmos_stage again." : "Then run it again."))
    }

    static let pythonRuntimeWaitMessage = "Waiting for consent in Gizmate: python gizmos run on the uv runtime, which is not installed yet. "
        + "A card on the Mac asks the person to install it, and this call does not wait for the answer; call gizmos_run again once they have."

    /// The acquisitions a run over MCP still performs: what is read off the
    /// Mac and asks nobody. Every other one waits for the person (ask,
    /// dictation, files), shows something (screenshot, drawnScreen) or reads
    /// their screen (selection, clipboard, finderSelection, frontWindow),
    /// and a headless run fails at once for those instead. tester1 round 16
    /// N8: an agent guessed ko_KR for a Mac set to en_KR, since no call
    /// answered with the locale and the guide said nothing is acquired.
    /// The battery joined in round 18 (request 8), for the same reason.
    static let headlessAcquisitions: Set<String> = [LocaleAcquisition.acquisition, PowerAcquisition.acquisition]

    /// "locale and power", "a, b and c": the headless list as a sentence.
    static func listed(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }

    static func acquiresHeadless(_ port: GizmoPortV2) -> Bool {
        !headlessAcquisitions.isDisjoint(with: port.acquisition)
    }

    /// Every input a headless run is missing, where a person's run would have
    /// found each one, and the bindings that supply them.
    static func unboundInputsMessage(_ ports: [GizmoPortV2], operationID: String, gizmoID: String) -> String {
        let names = ports.map { port in
            let source = port.acquisition.isEmpty ? "" : "; on the Mac it comes from " + port.acquisition.joined(separator: ", then ")
            return "\"\(port.name)\" (\(portType(port))\(source))"
        }.joined(separator: ", ")
        let bindings = ports.map { "\"\($0.name)\": {\"kind\":\"inline\",\"value\":<\(portType($0))>}" }.joined(separator: ", ")
        return "operation \"\(operationID)\" of \(gizmoID) needs input\(ports.count == 1 ? "" : "s") \(names), and a run over MCP acquires nothing but \(listed(headlessAcquisitions.sorted())). "
            + "Call gizmos_run again with inputs {\(bindings)}; an artifact binds as {\"kind\":\"artifact\",\"artifact\":{\"id\":<artifact id>}}."
    }

    static func portType(_ port: GizmoPortV2) -> String {
        port.multiple ? "an array of \(port.type.rawValue) values" : port.type.rawValue
    }

    static func compatible(_ from: GizmoDataTypeV2, with to: GizmoDataTypeV2) -> Bool {
        from == to || ([.text, .markdown].contains(from) && [.text, .markdown].contains(to)) ||
        ([.image, .audio, .video].contains(from) && to == .file)
    }

    /// Every file path a typed value names, for the agent's inline check.
    static func filePaths(in value: GizmoValueV2, type: GizmoDataTypeV2, multiple: Bool) -> [URL] {
        fileEntries(in: value, type: type, multiple: multiple).map(\.url)
    }

    /// Every file value inside a value, with the type it was declared as and
    /// the isDirectory Gizmate recorded when a run took it.
    static func fileEntries(in value: GizmoValueV2, type: GizmoDataTypeV2, multiple: Bool) -> [(url: URL, type: GizmoDataTypeV2, isDirectory: Bool)] {
        if multiple, let values = value.arrayValue { return values.flatMap { fileEntries(in: $0, type: type, multiple: false) } }
        if [.file, .image, .audio, .video].contains(type), let object = value.objectValue, let path = object["path"]?.stringValue {
            return [(URL(fileURLWithPath: path), type, object["isDirectory"]?.boolValue == true)]
        }
        if type == .collection, let items = value.arrayValue {
            return items.flatMap { item -> [(url: URL, type: GizmoDataTypeV2, isDirectory: Bool)] in
                guard let name = item["type"]?.stringValue, let itemType = GizmoDataTypeV2(rawValue: name), let payload = item["value"] else { return [] }
                return fileEntries(in: payload, type: itemType, multiple: false)
            }
        }
        if type == .table, let table = try? value.decode(GizmoTableValueV2.self) {
            return table.rows.flatMap { row in table.columns.flatMap { column in row.values[column.name].map { fileEntries(in: $0, type: column.type, multiple: false) } ?? [] } }
        }
        return []
    }

    /// The folders a value Gizmate already kept names: a run's record or an
    /// artifact holds a folder as itself, outside the copies under Inputs, so
    /// running with it again needs the folder as a root (tester1 round 12, N5).
    static func keptFolders(in value: GizmoValueV2, type: GizmoDataTypeV2, multiple: Bool) -> [URL] {
        fileEntries(in: value, type: type, multiple: multiple).filter { $0.type == .file && $0.isDirectory }.map(\.url)
    }

    static func validateFileAccess(_ value: GizmoValueV2, type: GizmoDataTypeV2, multiple: Bool, roots: [URL]) throws {
        if multiple, let values = value.arrayValue {
            for item in values { try validateFileAccess(item, type: type, multiple: false, roots: roots) }
        } else if [.file, .image, .audio, .video].contains(type), let path = value.objectValue?["path"]?.stringValue {
            _ = try GizmoDisk.fileOrFolder(URL(fileURLWithPath: path), within: roots, allowsFolder: type == .file)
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
