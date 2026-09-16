import Foundation
import Combine
import CryptoKit
import GizmateToolAgentCore

/// Reads sidecar stderr synchronously on its readability callback, so process
/// termination cannot invalidate a queued main-actor delivery of the last bytes.
private final class AgentCoreStderrCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var line = Data()
    private var omittingLine = false
    private var diagnostic = Data()

    func consume(_ handle: FileHandle) {
        lock.lock()
        defer { lock.unlock() }
        append(handle.availableData)
    }

    func finish(reading handle: FileHandle?) -> String {
        lock.lock()
        defer { lock.unlock() }
        handle?.readabilityHandler = nil
        if let handle { append(handle.availableData) }
        finishLine()
        return AgentCoreSidecarDiagnostic.boundedString(diagnostic)
    }

    func stop(reading handle: FileHandle?) {
        lock.lock()
        defer { lock.unlock() }
        handle?.readabilityHandler = nil
    }

    private func append(_ data: Data) {
        for byte in data {
            if byte == 10 {
                finishLine()
                continue
            }
            guard !omittingLine else { continue }
            line.append(byte)
            if line.count > AgentCoreSidecarDiagnostic.maximumRawLineBytes {
                line = Data()
                omittingLine = true
            }
        }
    }

    private func finishLine() {
        guard !line.isEmpty || omittingLine else { return }
        if omittingLine {
            appendDiagnostic("[stderr line omitted after exceeding the diagnostic limit]\n")
        } else {
            appendDiagnostic(AgentCoreSidecarDiagnostic.sanitize(line))
            appendDiagnostic("\n")
        }
        line = Data()
        omittingLine = false
    }

    private func appendDiagnostic(_ text: String) {
        diagnostic.append(contentsOf: text.utf8)
        if diagnostic.count > AgentCoreSidecarDiagnostic.maximumDiagnosticBytes {
            diagnostic = Data(diagnostic.suffix(AgentCoreSidecarDiagnostic.maximumDiagnosticBytes))
        }
    }
}

private enum AgentCoreSidecarDiagnostic {
    static let maximumDiagnosticBytes = 4_096
    static let maximumRawLineBytes = 4_096

    static func sanitize(_ data: Data) -> String {
        let text = String(decoding: data, as: UTF8.self)
        let printable = String(text.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) || $0 == "\n" || $0 == "\t"
        })
        let patterns = [
            #"(?i)(authorization\s*:\s*bearer\s+)[^\s]+"#,
            #"(?i)(bearer\s+)[A-Za-z0-9._~+/=-]+"#,
            #"(?i)((?:["']?)(?:api[_-]?key|access[_-]?token(?:or[_-]?key)?|token|password|secret|credential)["']?\s*[:=]\s*)(?:"(?:\\.|[^"\\])*(?:"|$)|'(?:\\.|[^'\\])*(?:'|$)|\S+)"#
        ]
        var redacted = printable
        for pattern in patterns {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(redacted.startIndex..., in: redacted)
            redacted = expression.stringByReplacingMatches(in: redacted, range: range, withTemplate: "$1[REDACTED]")
        }
        return redacted.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func boundedString(_ data: Data) -> String {
        var bytes = Data(data.suffix(maximumDiagnosticBytes))
        while !bytes.isEmpty, String(data: bytes, encoding: .utf8) == nil {
            bytes.removeFirst()
        }
        return String(data: bytes, encoding: .utf8) ?? ""
    }
}

@MainActor
public final class AgentCoreService: ObservableObject {
    public typealias Host = (String, GizmoValueV2, String) async throws -> GizmoValueV2
    private let dataRoot: URL
    private let host: Host
    private let runtimeOverride: ToolAgentRuntimeLocation?
    private var conversations: [String: AgentCoreConversation] = [:]
    public init(dataRoot: URL, host: @escaping Host) { self.dataRoot = dataRoot; self.host = host; self.runtimeOverride = nil }
    init(dataRoot: URL, host: @escaping Host, runtime: ToolAgentRuntimeLocation) { self.dataRoot = dataRoot; self.host = host; self.runtimeOverride = runtime }
    public func conversation(
        id: String = "home",
        instruction: String? = nil,
        defaultConfiguration: AgentCoreChatConfiguration = .fallback
    ) -> AgentCoreConversation {
        if let existing = conversations[id] { return existing }
        let value = AgentCoreConversation(
            id: id,
            instruction: instruction,
            dataRoot: dataRoot,
            host: host,
            runtime: runtimeOverride,
            defaultConfiguration: defaultConfiguration
        )
        conversations[id] = value
        return value
    }
    public func runAgent(sessionID: String, instruction: String, input: GizmoValueV2, modelID: String, outputs: [GizmoPortV2] = [], attachments: [AgentCoreAttachment] = [], maxSteps: Int? = nil, reasoning: String = "medium") async throws -> [String: GizmoValueV2] {
        let conversation = conversation(id: sessionID, instruction: instruction)
        let payload = GizmoValueV2.object(["input": input, "requiredOutputs": try GizmoValueV2(encoding: outputs)])
        let text = String(decoding: try JSONEncoder().encode(payload), as: UTF8.self)
        return try await withTaskCancellationHandler {
            try await conversation.performSend("Run your agent profile. Return all required named outputs with agent_finish.\n" + text, modelID: modelID, attachments: attachments, maxSteps: maxSteps, reasoning: reasoning)
            guard let result = conversation.outputs else { throw AgentCoreError.failure("Agent ended without returning its named outputs") }
            return result
        } onCancel: { Task { @MainActor in conversation.cancel() } }
    }
}

@MainActor
public final class AgentCoreConversation: ObservableObject {
    public let id: String
    @Published public private(set) var messages: [AgentCoreMessage] = []
    @Published public private(set) var timeline: [AgentCoreTimelineItem] = []
    @Published public private(set) var events: [AgentCoreToolEvent] = []
    @Published public private(set) var pendingQuestion: AgentCoreQuestion?
    @Published public private(set) var drafts: [AgentCoreDraft] = []
    @Published public private(set) var isRunning = false
    /// Owned by the conversation rather than a view, so an elapsed status
    /// survives moving away from Home and returning during the same turn.
    @Published public private(set) var runningSince: Date?
    @Published public private(set) var error: String?
    @Published public private(set) var configuration: AgentCoreChatConfiguration
    @Published private(set) var usage: AgentCoreUsage?
    @Published private(set) var capabilities: AgentCoreCapabilities?
    public private(set) var outputs: [String: GizmoValueV2]?
    private let instruction: String?
    private let root: URL
    private let sessionKey: String
    /// Exact private workspace used by CoreAgent for the current conversation epoch.
    /// Callers must validate/import files within this directory, not its parents.
    public var workspaceURL: URL {
        root.appendingPathComponent(epoch, isDirectory: true)
            .appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(sessionKey, isDirectory: true)
            .appendingPathComponent("workspace", isDirectory: true)
    }
    private let host: AgentCoreService.Host
    private let runtimeOverride: ToolAgentRuntimeLocation?
    private var currentTurnID: UUID?
    private var turnCancelled = false
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    private var epoch = UUID().uuidString
    private var modelID: String?
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var errorOutput: FileHandle?
    private var stderrCapture: AgentCoreStderrCapture?
    private var buffer = Data()
    private var requests: [String: CheckedContinuation<GizmoValueV2, Error>] = [:]
    private var hostTasks: [String: Task<Void, Never>] = [:]
    private var questionContinuation: CheckedContinuation<GizmoValueV2, Error>?
    private var pendingPolicyRequestID: String?
    private var policyRevision = UUID()
    private var assistantID: String?
    private var restoreTranscriptBeforePendingMessage = false
    private var processGeneration = UUID()
    private var opened = false
    private struct Snapshot: Codable {
        var epoch: String
        var modelID: String?
        var configuration: AgentCoreChatConfiguration?
        var messages: [AgentCoreMessage]
        var events: [AgentCoreToolEvent]
        var drafts: [AgentCoreDraft]
        var timeline: [AgentCoreTimelineItem]?
    }
    init(
        id: String,
        instruction: String?,
        dataRoot: URL,
        host: @escaping AgentCoreService.Host,
        runtime: ToolAgentRuntimeLocation? = nil,
        defaultConfiguration: AgentCoreChatConfiguration = .fallback
    ) {
        self.id = id
        self.instruction = instruction
        self.host = host
        self.runtimeOverride = runtime
        self.configuration = defaultConfiguration
        self.modelID = defaultConfiguration.modelID.isEmpty ? nil : defaultConfiguration.modelID
        let hash = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        self.sessionKey = hash
        self.root = dataRoot.appendingPathComponent("conversations").appendingPathComponent(hash)
        if let data = try? Data(contentsOf: root.appendingPathComponent("display.json")), let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) {
            epoch = snapshot.epoch
            modelID = snapshot.modelID
            var migrated = snapshot.configuration ?? defaultConfiguration
            if snapshot.configuration == nil, let legacyModelID = snapshot.modelID { migrated.modelID = legacyModelID }
            configuration = migrated
            messages = snapshot.messages; events = snapshot.events; drafts = snapshot.drafts
            // Older snapshots did not record cross-kind ordering. Preserve every
            // item deterministically; all new events use the persisted timeline.
            timeline = snapshot.timeline ?? messages.map { .init(kind: .message, referenceID: $0.id) }
                + events.map { .init(kind: .tool, referenceID: $0.id) }
                + drafts.map { .init(kind: .draft, referenceID: $0.id) }
            if normalizeInterruptedTools() { persist() }
        }
    }
    public func updateConfiguration(_ value: AgentCoreChatConfiguration) async {
        let modelChanged = configuration.modelID != value.modelID
        let reasoningChanged = configuration.reasoningEffort != value.reasoningEffort
        let permissionsChanged = configuration.permissionMode != value.permissionMode
            || configuration.confirmBigActions != value.confirmBigActions
        if isRunning, modelChanged || permissionsChanged {
            cancel()
            await withCheckedContinuation { idleWaiters.append($0) }
        }
        configuration = value
        modelID = value.modelID.isEmpty ? modelID : value.modelID
        if permissionsChanged {
            policyRevision = UUID()
            if pendingPolicyRequestID != nil {
                questionContinuation?.resume(throwing: AgentCoreError.failure("Permissions changed while approval was pending."))
                questionContinuation = nil
                pendingQuestion = nil
                pendingPolicyRequestID = nil
            }
        }
        persist()
        guard opened else { return }
        do {
            if modelChanged {
                stopProcess()
                try await ensureOpen(modelID: value.modelID)
            }
            if reasoningChanged || modelChanged {
                if modelChanged,
                   let available = capabilities?.reasoning.available,
                   !available.contains(configuration.reasoningEffort) {
                    configuration.reasoningEffort = available.contains(.medium)
                        ? .medium
                        : (available.first ?? .off)
                    persist()
                }
                let response = try await request([
                    "type": .string("tune"),
                    "reasoning": .string(configuration.reasoningEffort.rawValue)
                ])
                decodeCapabilities(response["capabilities"])
            }
        } catch {
            self.error = Self.errorMessage(error)
        }
    }
    /// A new client has no live child process for cached running tool events.
    /// Keep their identity/results, but make the interrupted outcome explicit.
    private func normalizeInterruptedTools() -> Bool {
        var changed = false
        for index in events.indices where events[index].status == "running" {
            var result = events[index].result?.objectValue ?? [:]
            if let prior = events[index].result, prior.objectValue == nil { result["details"] = prior }
            var content = result["content"]?.arrayValue ?? []
            content.append(.object(["type": .string("text"), "text": .string("Interrupted when Gizmate closed. This tool's outcome is unknown; inspect its saved results before running it again.")]))
            result["content"] = .array(content)
            events[index].status = "failed"
            events[index].result = .object(result)
            changed = true
        }
        return changed
    }
    public func send(_ text: String, modelID: String, attachments: [AgentCoreAttachment] = [], reasoning: String = "medium") async {
        do { try await performSend(text, modelID: modelID, attachments: attachments, reasoning: reasoning) }
        catch { self.error = Self.errorMessage(error) }
    }
    public func send(_ text: String, attachments: [AgentCoreAttachment] = []) async {
        guard !configuration.modelID.isEmpty else {
            error = "Choose a model for this conversation."
            return
        }
        await send(
            text,
            modelID: configuration.modelID,
            attachments: attachments,
            reasoning: configuration.reasoningEffort.rawValue
        )
    }
    public func refreshUsage() async {
        guard opened else { return }
        do {
            let value = try await request(["type": .string("usage")])
            usage = try value.decode(AgentCoreUsage.self)
        } catch { self.error = Self.errorMessage(error) }
    }
    public func compact() async {
        guard opened else { return }
        do {
            let value = try await request(["type": .string("compact")])
            usage = try value.decode(AgentCoreUsage.self)
        } catch { self.error = Self.errorMessage(error) }
    }
    func performSend(_ text: String, modelID: String, attachments: [AgentCoreAttachment], maxSteps: Int? = nil, reasoning: String = "medium") async throws {
        guard AgentReasoningEffort(rawValue: reasoning) != nil else { throw AgentCoreError.failure("Unsupported agent reasoning level") }
        if let maxSteps, !(1...100).contains(maxSteps) { throw AgentCoreError.failure("Agent maxSteps must be between 1 and 100") }
        guard !isRunning else { throw AgentCoreError.failure("This conversation is already running") }
        markRunning(); error = nil; outputs = nil; currentTurnID = UUID(); turnCancelled = false
        defer { assistantID = nil; currentTurnID = nil; persist(); markIdle() }
        try Task.checkCancellation()
        restoreTranscriptBeforePendingMessage = messages.isEmpty
        appendMessage(.init(role: "user", text: text, attachments: attachments.map { var value = $0; value.dataBase64 = nil; return value }))
        assistantID = nil; persist()
        try await ensureOpen(modelID: modelID)
        try Task.checkCancellation()
        if turnCancelled { throw CancellationError() }
        let references = try attachments.map { attachment -> GizmoValueV2 in
            var metadata: [String: GizmoValueV2] = ["name": .string(attachment.name)]
            if let reference = attachment.artifactReference {
                metadata["artifactReference"] = try .init(encoding: reference)
                metadata["artifactID"] = .string(reference.id)
            } else if let id = attachment.artifactID { metadata["artifactID"] = .string(id) }
            if let gizmoID = attachment.gizmoID { metadata["gizmoID"] = .string(gizmoID) }
            return .object(metadata)
        }
        var prompt = text
        if !references.isEmpty { prompt += "\nAttached artifacts: " + String(decoding: try JSONEncoder().encode(references), as: UTF8.self) }
        let images: [GizmoValueV2] = attachments.compactMap {
            guard let mime = $0.mimeType, mime.hasPrefix("image/"), let data = $0.dataBase64 else { return nil }
            return .object(["type": .string("image"), "mimeType": .string(mime), "data": .string(data)])
        }
        do {
            var frame: [String: GizmoValueV2] = ["type": .string("prompt"), "text": .string(prompt), "images": .array(images), "reasoning": .string(reasoning)]
            if let maxSteps { frame["maxSteps"] = .number(Double(maxSteps)) }
            let result = try await request(frame)
            outputs = result["outputs"]?.objectValue
        } catch { self.error = Self.errorMessage(error); throw error }
    }
    public func steer(_ text: String) async {
        guard isRunning else { return }
        do {
            _ = try await request(["type": .string("steer"), "text": .string(text)])
            appendMessage(.init(role: "user", text: text)); persist()
        } catch { self.error = Self.errorMessage(error) }
    }
    public func cancel() {
        turnCancelled = true
        questionContinuation?.resume(throwing: CancellationError()); questionContinuation = nil; pendingQuestion = nil; pendingPolicyRequestID = nil
        for task in hostTasks.values { task.cancel() }
        hostTasks.removeAll()
        Task { _ = try? await request(["type": .string("cancel")]) }
        let turn = currentTurnID
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, let turn, self.currentTurnID == turn else { return }
            self.stopProcess()
        }
    }
    public func clear() async {
        if isRunning {
            cancel()
            await withCheckedContinuation { idleWaiters.append($0) }
        }
        stopProcess(); epoch = UUID().uuidString; messages = []; events = []; drafts = []; timeline = []; outputs = nil; error = nil; persist()
    }
    public func resume() async {
        guard !isRunning, let modelID else { return }
        markRunning()
        defer { markIdle() }
        do { try await ensureOpen(modelID: modelID) } catch { self.error = Self.errorMessage(error) }
    }
    public func answer(_ answers: [String]) async {
        guard var question = pendingQuestion, !answers.isEmpty else { return }
        let completedAnswers = answers.count == question.items.count ? answers : question.answers + answers
        guard completedAnswers.count <= question.items.count,
              zip(completedAnswers, question.items).allSatisfy({ answer, item in
                  item.options.contains(answer) || answer == AgentCoreQuestion.decideAnswer
              }) else { return }
        question.answers = completedAnswers
        guard completedAnswers.count == question.items.count else {
            pendingQuestion = question
            return
        }
        pendingQuestion = nil
        questionContinuation?.resume(returning: .object(["answers": .array(completedAnswers.map(GizmoValueV2.string))]))
        questionContinuation = nil
        appendMessage(.init(role: "user", text: completedAnswers.joined(separator: "\n"))); persist()
    }
    public func selectAnswer(_ answer: String, questionID: String, index: Int) async {
        guard let question = pendingQuestion, question.id == questionID, question.answers.count == index else { return }
        await self.answer([answer])
    }
    private func ensureOpen(modelID: String) async throws {
        if self.modelID != modelID { stopProcess() }
        self.modelID = modelID
        if opened { return }
        try launch()
        let model = LLMModel.option(id: modelID)
        let provider: String
        switch model.backend { case .ollama: provider = "ollama"; case .cloud(let value): provider = value.rawValue }
        var frame: [String: GizmoValueV2] = ["type": .string("open"), "sessionID": .string(id), "dataRoot": .string(root.appendingPathComponent(epoch).path), "model": .object(["provider": .string(provider), "id": .string(model.apiModelID), "supportsImages": .bool(model.supportsImages)])]
        if let instruction { frame["instruction"] = .string(instruction) }
        let response = try await request(frame)
        decodeCapabilities(response["capabilities"])
        opened = true; persist()
    }
    private func launch() throws {
        if process?.isRunning == true { return }
        let runtime = try runtimeOverride ?? ToolAgentRuntimeLocation.resolve(entry: "core-agent-service.mjs")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let child = Process(), stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        child.executableURL = runtime.node; child.arguments = [runtime.agent.path]
        child.currentDirectoryURL = root
        child.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": root.path, "TMPDIR": NSTemporaryDirectory()]
        child.standardInput = stdin; child.standardOutput = stdout; child.standardError = stderr
        let generation = UUID(); processGeneration = generation
        let stderrCapture = AgentCoreStderrCapture()
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            Task { @MainActor [weak self] in guard let self, self.processGeneration == generation else { return }; self.receive(data) }
        }
        stderr.fileHandleForReading.readabilityHandler = { handle in
            stderrCapture.consume(handle)
        }
        child.terminationHandler = { [weak self] child in Task { @MainActor [weak self] in
            guard let self, self.processGeneration == generation else { return }
            let diagnostic = self.stderrCapture?.finish(reading: self.errorOutput) ?? ""
            let message = self.terminationMessage(for: child, diagnostic: diagnostic)
            self.releaseProcessHandles(terminating: false)
            self.failPending(message); self.opened = false
        } }
        try child.run(); process = child; input = stdin.fileHandleForWriting; output = stdout.fileHandleForReading; errorOutput = stderr.fileHandleForReading; self.stderrCapture = stderrCapture
    }
    private func request(_ frame: [String: GizmoValueV2]) async throws -> GizmoValueV2 {
        guard process?.isRunning == true else { throw AgentCoreError.failure("Agent process is unavailable") }
        let requestID = UUID().uuidString
        return try await withCheckedThrowingContinuation { continuation in
            requests[requestID] = continuation
            do { var value = frame; value["requestID"] = .string(requestID); try write(value) }
            catch { requests.removeValue(forKey: requestID)?.resume(throwing: error) }
        }
    }
    private func write(_ frame: [String: GizmoValueV2]) throws {
        guard let input else { throw AgentCoreError.failure("Agent input is closed") }
        var data = try JSONEncoder().encode(frame); data.append(10); try input.write(contentsOf: data)
    }
    private func receive(_ data: Data) {
        if data.isEmpty { output?.readabilityHandler = nil; return }
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 10) {
            let line = buffer[..<newline]; buffer.removeSubrange(...newline)
            guard let value = try? JSONDecoder().decode(GizmoValueV2.self, from: line) else { continue }
            handle(value)
        }
    }
    func handle(_ value: GizmoValueV2) {
        switch value["type"]?.stringValue {
        case "response":
            guard let requestID = value["requestID"]?.stringValue, let continuation = requests.removeValue(forKey: requestID) else { return }
            if let error = value["error"]?.stringValue { continuation.resume(throwing: AgentCoreError.failure(error)) }
            else { continuation.resume(returning: value["result"] ?? .null) }
        case "transcript":
            if let rows = value["messages"]?.arrayValue, messages.isEmpty || restoreTranscriptBeforePendingMessage {
                let pendingMessages = restoreTranscriptBeforePendingMessage ? messages : []
                let pendingTimeline = restoreTranscriptBeforePendingMessage ? timeline : []
                messages = rows.compactMap { row in guard let role = row["role"]?.stringValue, let text = row["text"]?.stringValue, !text.isEmpty else { return nil }; return .init(role: role, text: text) }
                timeline = messages.map { .init(kind: .message, referenceID: $0.id) } + pendingTimeline
                messages += pendingMessages
                restoreTranscriptBeforePendingMessage = false
            }
        case "text":
            guard let delta = value["delta"]?.stringValue else { return }
            if let assistantID, let index = messages.firstIndex(where: { $0.id == assistantID }) { messages[index].text += delta }
            else { let message = AgentCoreMessage(role: "assistant", text: delta); assistantID = message.id; appendMessage(message) }
            persist()
        case "tool":
            guard let eventID = value["id"]?.stringValue, let name = value["name"]?.stringValue, let status = value["status"]?.stringValue else { return }
            let event = AgentCoreToolEvent(id: eventID, name: name, status: status, result: value["result"])
            if let index = events.firstIndex(where: { $0.id == eventID }) { events[index] = event } else { events.append(event); recordTimeline(.tool, referenceID: eventID) }
            assistantID = nil; persist()
        case "draft":
            guard let draft = value["value"], let draftID = draft["draftID"]?.stringValue ?? draft["id"]?.stringValue else { return }
            drafts.removeAll { $0.id == draftID }; drafts.append(.init(id: draftID, value: draft)); recordTimeline(.draft, referenceID: draftID); persist()
        case "outputs": outputs = value["value"]?.objectValue
        case "usage":
            if let payload = value["value"] { usage = try? payload.decode(AgentCoreUsage.self) }
        case "host_request": handleHost(value)
        default: break
        }
    }
    private func decodeCapabilities(_ value: GizmoValueV2?) {
        guard let value, let decoded = try? value.decode(AgentCoreCapabilities.self) else { return }
        capabilities = decoded
    }
    private func handleHost(_ value: GizmoValueV2) {
        guard let requestID = value["requestID"]?.stringValue, let method = value["method"]?.stringValue else { return }
        let params = value["params"] ?? .null
        let generation = processGeneration
        hostTasks[requestID] = Task { [weak self] in
            guard let self else { return }
            defer { self.hostTasks.removeValue(forKey: requestID) }
            do {
                let result: GizmoValueV2
                if method == "model_auth" { result = try await self.resolveAuth(params) }
                else if method == "ask_user" {
                    let items = try Self.questionItems(from: params)
                    result = try await withCheckedThrowingContinuation { continuation in
                        self.questionContinuation?.resume(throwing: AgentCoreError.failure("Question superseded"))
                        self.questionContinuation = continuation; self.pendingQuestion = .init(id: requestID, items: items)
                    }
                } else {
                    try await self.authorizeHostMethod(method, requestID: requestID)
                    result = try await self.host(method, params, self.id)
                }
                try Task.checkCancellation()
                guard self.processGeneration == generation else { return }
                try self.write(["type": .string("host_response"), "requestID": .string(requestID), "result": result])
            } catch {
                guard self.processGeneration == generation else { return }
                try? self.write(["type": .string("host_response"), "requestID": .string(requestID), "error": .string(Self.errorMessage(error))])
            }
        }
    }
    private func authorizeHostMethod(_ method: String, requestID: String) async throws {
        let decision = AgentCorePermissionPolicy(configuration: configuration)
            .decision(for: .forHostMethod(method))
        switch decision {
        case .allow:
            return
        case .block(let reason):
            throw AgentCoreError.failure(reason)
        case .confirm(let reason):
            let revision = policyRevision
            let questionID = "permission-" + requestID
            let response = try await withCheckedThrowingContinuation { continuation in
                questionContinuation?.resume(throwing: AgentCoreError.failure("Question superseded"))
                questionContinuation = continuation
                pendingPolicyRequestID = questionID
                pendingQuestion = .init(id: questionID, items: [
                    .init(question: reason, options: ["Allow once", "Cancel"])
                ])
            }
            pendingPolicyRequestID = nil
            guard policyRevision == revision else {
                throw AgentCoreError.failure("Permissions changed while approval was pending.")
            }
            guard response["answers"]?.arrayValue?.first?.stringValue == "Allow once" else {
                throw AgentCoreError.failure("Cancelled")
            }
        }
    }
    private func resolveAuth(_ params: GizmoValueV2) async throws -> GizmoValueV2 {
        guard let name = params["provider"]?.stringValue, let provider = CloudProvider(rawValue: name) else { throw AgentCoreError.failure("Unknown model account") }
        let token: String
        switch provider {
        case .openAICodex: token = try await CodexCredentialBroker.resolveAccessToken().token
        case .anthropicClaudeCode: token = try await ClaudeCodeCredentialBroker.resolveAccessToken()
        default:
            guard let key = KeychainStore.apiKey(for: provider), !key.isEmpty else { throw AgentCoreError.failure("Add an API key for the selected model in Settings") }
            token = key
        }
        return .object(["accessTokenOrKey": .string(token)])
    }
    static func errorMessage(_ error: Error) -> String {
        error is CancellationError ? "Cancelled" : error.localizedDescription
    }
    static func questionItems(from params: GizmoValueV2) throws -> [AgentCoreQuestionItem] {
        guard let questions = params["questions"]?.arrayValue, !questions.isEmpty, questions.count <= 6 else {
            throw AgentCoreError.failure("No questions supplied")
        }
        return try questions.map { value in
            guard let rawQuestion = value["question"]?.stringValue, rawQuestion.utf8.count <= ToolAgentProtocolLimitsV1.askUserQuestionBytes,
                  !rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let rawOptions = value["options"]?.arrayValue, (2...4).contains(rawOptions.count) else {
                throw AgentCoreError.failure("Each question needs two to four choices")
            }
            let question = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
            let options = rawOptions.compactMap { option -> String? in
                guard let rawOption = option.stringValue, rawOption.utf8.count <= ToolAgentProtocolLimitsV1.askUserOptionBytes else { return nil }
                return rawOption.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard options.count == rawOptions.count, options.allSatisfy({ !$0.isEmpty }) else {
                throw AgentCoreError.failure("Each question choice must be nonempty")
            }
            return .init(question: question, options: options)
        }
    }
    private func appendMessage(_ message: AgentCoreMessage) {
        messages.append(message)
        recordTimeline(.message, referenceID: message.id)
    }
    private func recordTimeline(_ kind: AgentCoreTimelineItem.Kind, referenceID: String) {
        let item = AgentCoreTimelineItem(kind: kind, referenceID: referenceID)
        if !timeline.contains(where: { $0.id == item.id }) { timeline.append(item) }
    }
    private func markIdle() {
        isRunning = false
        runningSince = nil
        let waiters = idleWaiters; idleWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }
    private func markRunning() {
        isRunning = true
        runningSince = Date()
    }
    private func persist() {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let snapshot = Snapshot(
                epoch: epoch,
                modelID: modelID,
                configuration: configuration,
                messages: messages,
                events: events,
                drafts: drafts,
                timeline: timeline
            )
            try JSONEncoder().encode(snapshot).write(to: root.appendingPathComponent("display.json"), options: .atomic)
        } catch { self.error = "Could not save this conversation: " + error.localizedDescription }
    }
    private func failPending(_ message: String) {
        let pending = requests; requests.removeAll(); for value in pending.values { value.resume(throwing: AgentCoreError.failure(message)) }
        questionContinuation?.resume(throwing: AgentCoreError.failure(message)); questionContinuation = nil; pendingQuestion = nil; pendingPolicyRequestID = nil
        for task in hostTasks.values { task.cancel() }; hostTasks.removeAll()
    }
    private func stopProcess() {
        releaseProcessHandles(terminating: true); opened = false; failPending("Agent session closed")
    }
    private func releaseProcessHandles(terminating: Bool) {
        let child = process
        processGeneration = UUID()
        output?.readabilityHandler = nil; stderrCapture?.stop(reading: errorOutput)
        try? input?.close()
        child?.terminationHandler = nil
        if terminating, child?.isRunning == true { child?.terminate() }
        process = nil; input = nil; output = nil; errorOutput = nil; stderrCapture = nil; buffer = Data()
    }
    private func terminationMessage(for child: Process, diagnostic: String) -> String {
        let outcome: String
        switch child.terminationReason {
        case .exit: outcome = "exited with status \(child.terminationStatus)"
        case .uncaughtSignal: outcome = "was terminated by signal \(child.terminationStatus)"
        @unknown default: outcome = "stopped with status \(child.terminationStatus)"
        }
        return diagnostic.isEmpty ? "Agent process \(outcome)" : "Agent process \(outcome): \(diagnostic)"
    }
    static func sanitizedDiagnostic(_ data: Data) -> String {
        AgentCoreSidecarDiagnostic.boundedString(Data(AgentCoreSidecarDiagnostic.sanitize(data).utf8))
    }
    deinit {
        output?.readabilityHandler = nil; stderrCapture?.stop(reading: errorOutput)
        try? input?.close(); process?.terminationHandler = nil; process?.terminate()
    }
}
