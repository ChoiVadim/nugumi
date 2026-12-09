import AppKit
import Foundation

/// The coding agent Home talks to in `~/Gizmos`. Gizmate does not own the
/// agent: this is the person's own Claude Code or Codex, with their login,
/// their models and their settings, started in the folder whose AGENTS.md,
/// CLAUDE.md and skills teach it every gizmo there.
///
/// Home is a chat window over that CLI, the way Orca's native chat and
/// T3 Code are (both MIT; github.com/stablyai/orca, github.com/pingdotgg/t3code).
/// Their wire protocols are copied as they are, not redesigned:
/// - Claude: `claude --input-format stream-json --output-format stream-json
///   --permission-prompt-tool stdio`, the argv the Agent SDK builds
///   (T3 `ClaudeAdapterV2.makeClaudeQueryOptions`).
/// - Codex: `codex app-server`, JSON-RPC over stdio (T3 `CodexAdapterV2`).
enum CodingAgent: String, CaseIterable, Identifiable {
    case claude, codex

    var id: String { rawValue }
    var title: String { self == .claude ? "Claude Code" : "Codex" }
    var executable: URL? { CLITools.path(rawValue) }
    /// The vendors' own installers, as T3's `vendorCliInstall.ts` runs them. Neither needs Node or sudo.
    var installCommand: String {
        switch self {
        case .claude: ClaudeCLI.installCommand
        case .codex: "curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh"
        }
    }
}

/// The composer's permission picker, in Orca's words. Each agent gets its own flags.
enum ChatPermission: String, CaseIterable, Identifiable {
    case ask, acceptEdits, fullAccess

    var id: String { rawValue }
    var title: String {
        switch self {
        case .ask: "Ask"
        case .acceptEdits: "Accept edits"
        case .fullAccess: "Full access"
        }
    }
    var symbol: String {
        switch self {
        case .ask: "hand.raised"
        case .acceptEdits: "pencil.line"
        case .fullAccess: "exclamationmark.shield"
        }
    }
}

/// One row of the transcript.
struct ChatItem: Identifiable, Equatable {
    enum Kind: Equatable { case user, assistant, thinking, tool, error }

    let id: String
    var kind: Kind
    var text = ""
    // Tool rows (Orca's NativeChatToolLine): a verb, its target, and a detail behind a disclosure.
    var tool = ""
    var verb = ""
    var target = ""
    var detail = ""
    var output = ""
    var running = false
    var failed = false
}

/// A choice the agent is waiting on: an approval (Allow / Deny) or Claude's AskUserQuestion.
struct ChatPrompt: Identifiable {
    struct Option: Identifiable {
        let id = UUID()
        let label: String
        let description: String
        let deny: Bool
        let reply: Any
    }
    struct Question: Identifiable {
        var id: String { text }
        let text: String
        let header: String
        let options: [Option]
        let multiSelect: Bool
    }

    let id: String
    let title: String
    let detail: String
    let options: [Option]
    /// Non-empty for AskUserQuestion, which replaces the composer.
    var questions: [Question] = []
    let answer: (Any) -> Void
}

@MainActor
final class AgentChat: ObservableObject {
    static let shared = AgentChat()
    private static let agentKey = "com.gizmate.app.homeAgent"
    private static let permissionKey = "com.gizmate.app.homePermission"

    enum Setup: Equatable {
        case checking, ready
        case missing, installing, signedOut, signingIn
        case failed(String)
    }

    @Published private(set) var agent = CodingAgent(rawValue: UserDefaults.standard.string(forKey: agentKey) ?? "") ?? .claude
    @Published var permission = ChatPermission(rawValue: UserDefaults.standard.string(forKey: permissionKey) ?? "") ?? .acceptEdits {
        didSet {
            UserDefaults.standard.set(permission.rawValue, forKey: Self.permissionKey)
            driver?.permissionChanged()
        }
    }
    /// Claude only: an alias `claude --model` takes. Empty is the person's own default.
    @Published var model = "" { didSet { driver?.modelChanged() } }
    @Published private(set) var setup = Setup.checking
    @Published private(set) var items: [ChatItem] = []
    @Published private(set) var running = false
    @Published private(set) var turnStarted = Date()
    @Published var prompt: ChatPrompt?

    private var driver: ChatDriver?
    var folder: URL { WebGizmos.shared.root }

    // MARK: Setup: installed, signed in (T3's WelcomeAgentSetup, step by step)

    func check() {
        setup = .checking
        let agent = agent
        Task {
            guard let executable = agent.executable else { return self.setup = .missing }
            let signedIn: Bool
            switch agent {
            case .claude: signedIn = await ClaudeCLI.status() == .signedIn
            case .codex: signedIn = await CLIProcess.run(executable, ["login", "status"], timeout: 10).status == 0
            }
            guard agent == self.agent else { return }
            self.setup = signedIn ? .ready : .signedOut
        }
    }

    func install() {
        setup = .installing
        let agent = agent
        Task {
            let (code, _) = await CLIProcess.run(URL(fileURLWithPath: "/bin/sh"), ["-c", agent.installCommand], timeout: 900)
            guard agent == self.agent else { return }
            if code == 0, agent.executable != nil {
                CLIStatus.shared.refresh()
                self.check()
            } else {
                self.setup = .failed("Installing \(agent.title) did not finish. Run this in Terminal, then check again:\n\(agent.installCommand)")
            }
        }
    }

    func signIn() {
        setup = .signingIn
        let agent = agent
        Task {
            do {
                switch agent {
                case .claude:
                    try await ClaudeCLI.signIn()
                case .codex:
                    // `codex login` opens the browser itself and waits for its localhost callback.
                    guard let executable = agent.executable else { throw CLIError("Install Codex first.") }
                    _ = await CLIProcess.run(executable, ["login"], timeout: 600)
                }
                CLIStatus.shared.refresh()
                self.check()
            } catch {
                self.setup = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: The conversation

    func switchAgent(_ next: CodingAgent) {
        guard next != agent else { return }
        agent = next
        UserDefaults.standard.set(next.rawValue, forKey: Self.agentKey)
        newChat()
        check()
    }

    func newChat() {
        driver?.close()
        driver = nil
        items = []
        prompt = nil
        running = false
        model = ""
    }

    func send(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, setup == .ready, !running else { return }
        items.append(ChatItem(id: UUID().uuidString, kind: .user, text: text))
        running = true
        stopping = false
        turnStarted = Date()
        if driver == nil { driver = agent == .claude ? ClaudeDriver(chat: self) : CodexDriver(chat: self) }
        driver?.send(text)
    }

    /// Set by Stop, so the interrupted turn's own error is not shown as a failure.
    private(set) var stopping = false

    func stop() {
        stopping = true
        prompt = nil
        driver?.interrupt()
    }

    // MARK: For the drivers

    func upsert(_ id: String, kind: ChatItem.Kind, _ change: (inout ChatItem) -> Void) {
        if let index = items.lastIndex(where: { $0.id == id }) {
            change(&items[index])
        } else {
            var item = ChatItem(id: id, kind: kind)
            change(&item)
            items.append(item)
        }
    }

    func has(_ id: String) -> Bool { items.contains { $0.id == id } }

    func fail(_ message: String) {
        items.append(ChatItem(id: UUID().uuidString, kind: .error, text: message))
    }

    func finishTurn() {
        running = false
        prompt = nil
        for index in items.indices where items[index].running { items[index].running = false }
    }

    func ended(_ driver: ChatDriver, _ message: String?) {
        guard driver === self.driver else { return }
        if running, let message { fail(message) }
        finishTurn()
    }
}

/// One live CLI process behind the chat.
@MainActor
protocol ChatDriver: AnyObject {
    func send(_ text: String)
    func interrupt()
    func permissionChanged()
    func modelChanged()
    func close()
}

private func json(_ line: String) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
}

private func pretty(_ value: Any?) -> String {
    guard let value else { return "" }
    if let string = value as? String { return string }
    guard JSONSerialization.isValidJSONObject(value),
          let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) else { return "\(value)" }
    return String(decoding: data, as: UTF8.self)
}

/// Lines come on a background queue; the main queue keeps their order.
private func onMain(_ body: @escaping @MainActor () -> Void) {
    DispatchQueue.main.async { MainActor.assumeIsolated(body) }
}

// MARK: - Claude Code

/// The Agent SDK's stdio protocol, spoken directly. A new chat starts with
/// `--session-id <uuid>`; a process started again (after a permission change
/// or a crash) continues it with `--resume <uuid>`.
@MainActor
final class ClaudeDriver: ChatDriver {
    private weak var chat: AgentChat?
    private var process: CLIProcess?
    private let session = UUID().uuidString.lowercased()
    private var started = false
    /// Assistant messages whose text arrived as stream deltas, so the whole message is not added twice.
    private var streamed = Set<String>()
    private var currentMessage = ""

    init(chat: AgentChat) { self.chat = chat }

    private func launch() -> CLIProcess? {
        if let process, process.isRunning { return process }
        guard let chat, let executable = CodingAgent.claude.executable else {
            chat?.fail("Claude Code is not installed.")
            return nil
        }
        var arguments = ["--output-format", "stream-json", "--verbose", "--input-format", "stream-json",
                         "--permission-prompt-tool", "stdio", "--include-partial-messages",
                         "--setting-sources", "user,project,local"]
        arguments += started ? ["--resume", session] : ["--session-id", session]
        switch chat.permission {
        case .ask: arguments += ["--permission-mode", "default"]
        case .acceptEdits: arguments += ["--permission-mode", "acceptEdits"]
        // Orca's choice: the flag, because older binaries reject the SDK's typed bypass.
        case .fullAccess: arguments += ["--dangerously-skip-permissions"]
        }
        if !chat.model.isEmpty { arguments += ["--model", chat.model] }
        var environment = CLITools.environment
        environment["CLAUDE_CODE_ENTRYPOINT"] = "sdk-ts"
        let process = CLIProcess(executable, arguments, environment: environment, directory: chat.folder)
        process.onLine = { [weak self] line in onMain { self?.handle(line) } }
        process.onExit = { [weak self, weak process] code, errors in
            onMain {
                guard let self, self.process === process else { return }
                self.process = nil
                self.chat?.ended(self, code == 0 ? nil : (errors.isEmpty ? "Claude Code stopped (exit \(code))." : errors))
            }
        }
        do { try process.start() } catch {
            chat.fail("Could not start Claude Code: \(error.localizedDescription)")
            return nil
        }
        process.send(["type": "control_request", "request_id": UUID().uuidString,
                      "request": ["subtype": "initialize", "hooks": NSNull()]])
        started = true
        self.process = process
        return process
    }

    func send(_ text: String) {
        guard let process = launch() else { return chat?.finishTurn() ?? () }
        process.send(["type": "user", "session_id": "", "parent_tool_use_id": NSNull(),
                      "message": ["role": "user", "content": [["type": "text", "text": text]]]])
    }

    func interrupt() {
        process?.send(["type": "control_request", "request_id": UUID().uuidString, "request": ["subtype": "interrupt"]])
    }

    /// Full access is a launch flag, so a new mode takes a new process; the next message resumes the session.
    func permissionChanged() {
        guard chat?.running == false else { return }
        close()
    }

    func modelChanged() {
        guard let chat, let process else { return }
        process.send(["type": "control_request", "request_id": UUID().uuidString,
                      "request": ["subtype": "set_model", "model": chat.model.isEmpty ? NSNull() as Any : chat.model as Any]])
    }

    func close() {
        let process = self.process
        self.process = nil
        process?.terminate()
    }

    private func handle(_ line: String) {
        guard let chat, let object = json(line) else { return }
        switch object["type"] as? String {
        case "stream_event":
            guard let event = object["event"] as? [String: Any] else { return }
            if event["type"] as? String == "message_start" {
                currentMessage = (event["message"] as? [String: Any])?["id"] as? String ?? UUID().uuidString
            }
            guard event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any], let index = event["index"] as? Int else { return }
            let id = "\(currentMessage):\(index)"
            if let text = delta["text"] as? String, delta["type"] as? String == "text_delta" {
                streamed.insert(currentMessage)
                chat.upsert(id, kind: .assistant) { $0.text += text }
            } else if let thinking = delta["thinking"] as? String, !thinking.isEmpty {
                streamed.insert(currentMessage)
                chat.upsert(id, kind: .thinking) { $0.text += thinking }
            }
        case "assistant":
            guard let message = object["message"] as? [String: Any],
                  let content = message["content"] as? [[String: Any]] else { return }
            let messageID = message["id"] as? String ?? UUID().uuidString
            for (index, block) in content.enumerated() {
                switch block["type"] as? String {
                case "text" where !streamed.contains(messageID):
                    chat.upsert("\(messageID):t\(index)", kind: .assistant) { $0.text = block["text"] as? String ?? "" }
                case "thinking" where !streamed.contains(messageID):
                    chat.upsert("\(messageID):r\(index)", kind: .thinking) { $0.text = block["thinking"] as? String ?? "" }
                case "tool_use":
                    guard let id = block["id"] as? String else { continue }
                    let name = block["name"] as? String ?? "Tool"
                    let input = block["input"] as? [String: Any] ?? [:]
                    chat.upsert(id, kind: .tool) { item in
                        item.tool = name
                        item.running = true
                        (item.verb, item.target, item.detail) = ToolLabel.claude(name, input, running: true, failed: false)
                    }
                default: break
                }
            }
        case "user":
            guard let content = (object["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return }
            for block in content where block["type"] as? String == "tool_result" {
                guard let id = block["tool_use_id"] as? String, chat.has(id) else { continue }
                let failed = block["is_error"] as? Bool ?? false
                let output: String
                if let text = block["content"] as? String { output = text } else {
                    output = (block["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
                }
                chat.upsert(id, kind: .tool) { item in
                    item.running = false
                    item.failed = failed
                    item.output = output
                    item.verb = ToolLabel.settle(item.verb, failed: failed)
                }
            }
        case "control_request":
            guard let request = object["request"] as? [String: Any], let requestID = object["request_id"] as? String else { return }
            if request["subtype"] as? String == "can_use_tool" {
                ask(requestID, request)
            } else {
                // Hooks and MCP calls the SDK would answer; this client registers none.
                reply(requestID, error: "Not supported by Gizmate")
            }
        case "result":
            if object["is_error"] as? Bool == true, !chat.stopping {
                chat.fail(object["result"] as? String ?? (object["errors"] as? [String])?.joined(separator: "\n") ?? "Claude Code stopped.")
            }
            chat.finishTurn()
        default:
            break
        }
    }

    private func ask(_ requestID: String, _ request: [String: Any]) {
        guard let chat else { return }
        let tool = request["tool_name"] as? String ?? "Tool"
        let input = request["input"] as? [String: Any] ?? [:]
        let answer: (Any) -> Void = { [weak self] response in
            self?.reply(requestID, response: response)
            self?.chat?.prompt = nil
        }
        if tool == "AskUserQuestion", let questions = input["questions"] as? [[String: Any]] {
            chat.prompt = ChatPrompt(
                id: requestID, title: "", detail: "", options: [],
                questions: questions.map { question in
                    ChatPrompt.Question(
                        text: question["question"] as? String ?? "",
                        header: question["header"] as? String ?? "",
                        options: (question["options"] as? [[String: Any]] ?? []).map {
                            let label = $0["label"] as? String ?? ""
                            return .init(label: label, description: $0["description"] as? String ?? "", deny: false, reply: label)
                        },
                        multiSelect: question["multiSelect"] as? Bool ?? false
                    )
                },
                answer: { answers in
                    answer(["behavior": "allow", "updatedInput": input.merging(["answers": answers]) { $1 }])
                }
            )
            return
        }
        let (_, target, detail) = ToolLabel.claude(tool, input, running: true, failed: false)
        var options: [ChatPrompt.Option] = [
            .init(label: "Allow", description: "", deny: false, reply: ["behavior": "allow", "updatedInput": input]),
        ]
        if let suggestions = request["permission_suggestions"] as? [Any], !suggestions.isEmpty {
            options.append(.init(label: "Allow for this session", description: "", deny: false,
                                 reply: ["behavior": "allow", "updatedInput": input, "updatedPermissions": suggestions]))
        }
        options.append(.init(label: "Deny", description: "", deny: true,
                             reply: ["behavior": "deny", "message": "The user declined this tool call."]))
        chat.prompt = ChatPrompt(
            id: requestID,
            title: request["description"] as? String ?? "\(request["display_name"] as? String ?? tool) \(target)",
            detail: detail,
            options: options,
            answer: answer
        )
    }

    private func reply(_ requestID: String, response: Any? = nil, error: String? = nil) {
        var body: [String: Any] = ["request_id": requestID]
        if let error {
            body["subtype"] = "error"
            body["error"] = error
        } else {
            body["subtype"] = "success"
            body["response"] = response ?? [:]
        }
        process?.send(["type": "control_response", "response": body])
    }
}

// MARK: - Codex

/// `codex app-server`: initialize, `thread/start` once, `turn/start` per
/// message. Approval and sandbox ride on every turn, as T3 sends them, so a
/// permission change applies to the next turn with no restart.
@MainActor
final class CodexDriver: ChatDriver {
    private weak var chat: AgentChat?
    private var process: CLIProcess?
    private var nextID = 1
    private var waiting: [Int: ([String: Any]?, String?) -> Void] = [:]
    private var thread: String?
    private var turn: String?

    init(chat: AgentChat) { self.chat = chat }

    private func request(_ method: String, _ params: [String: Any], then: @escaping ([String: Any]?, String?) -> Void = { _, _ in }) {
        let id = nextID
        nextID += 1
        waiting[id] = then
        process?.send(["id": id, "method": method, "params": params])
    }

    private var policy: (approval: Any, sandbox: [String: Any]) {
        switch chat?.permission ?? .ask {
        case .ask: ("untrusted", ["type": "readOnly"])
        case .acceptEdits: ("on-request", ["type": "workspaceWrite"])
        case .fullAccess: ("never", ["type": "dangerFullAccess"])
        }
    }

    func send(_ text: String) {
        guard let chat else { return }
        if process == nil {
            guard let executable = CodingAgent.codex.executable else {
                chat.fail("Codex is not installed.")
                return chat.finishTurn()
            }
            let process = CLIProcess(executable, ["app-server"], directory: chat.folder)
            process.onLine = { [weak self] line in onMain { self?.handle(line) } }
            process.onExit = { [weak self, weak process] code, errors in
                onMain {
                    guard let self, self.process === process else { return }
                    self.process = nil
                    self.thread = nil
                    self.chat?.ended(self, errors.isEmpty ? "Codex stopped (exit \(code))." : errors)
                }
            }
            do { try process.start() } catch {
                chat.fail("Could not start Codex: \(error.localizedDescription)")
                return chat.finishTurn()
            }
            self.process = process
            request("initialize", ["clientInfo": ["name": "gizmate", "title": "Gizmate", "version": "1"],
                                   "capabilities": ["experimentalApi": true]])
            process.send(["method": "initialized"])
        }
        let startTurn: (String) -> Void = { [weak self] thread in
            guard let self else { return }
            let policy = self.policy
            self.request("turn/start", ["threadId": thread, "input": [["type": "text", "text": text]],
                                        "approvalPolicy": policy.approval, "sandboxPolicy": policy.sandbox,
                                        "summary": "auto"]) { [weak self] result, error in
                if let error { self?.chat?.fail(error); self?.chat?.finishTurn() }
                self?.turn = (result?["turn"] as? [String: Any])?["id"] as? String
            }
        }
        if let thread { return startTurn(thread) }
        let policy = self.policy
        let sandbox = ["readOnly": "read-only", "workspaceWrite": "workspace-write"][policy.sandbox["type"] as? String ?? ""] ?? "danger-full-access"
        request("thread/start", ["cwd": chat.folder.path, "approvalPolicy": policy.approval, "sandbox": sandbox]) { [weak self] result, error in
            guard let thread = (result?["thread"] as? [String: Any])?["id"] as? String else {
                self?.chat?.fail(error ?? "Codex did not start a thread.")
                self?.chat?.finishTurn()
                return
            }
            self?.thread = thread
            startTurn(thread)
        }
    }

    func interrupt() {
        guard let thread, let turn else { return }
        request("turn/interrupt", ["threadId": thread, "turnId": turn])
    }

    func permissionChanged() {}
    func modelChanged() {}

    func close() {
        let process = self.process
        self.process = nil
        process?.terminate()
    }

    private func handle(_ line: String) {
        guard let chat, let object = json(line) else { return }
        let method = object["method"] as? String
        // A reply to one of ours.
        if method == nil, let id = object["id"] as? Int {
            let error = (object["error"] as? [String: Any])?["message"] as? String
            waiting.removeValue(forKey: id)?(object["result"] as? [String: Any], error)
            return
        }
        guard let method else { return }
        let params = object["params"] as? [String: Any] ?? [:]
        // A request from Codex: it waits for our answer.
        if let id = object["id"] {
            return serverRequest(id, method, params)
        }
        switch method {
        case "item/started", "item/completed":
            guard let item = params["item"] as? [String: Any] else { return }
            show(item, done: method == "item/completed")
        case "item/agentMessage/delta":
            guard let id = params["itemId"] as? String, let delta = params["delta"] as? String else { return }
            chat.upsert(id, kind: .assistant) { $0.text += delta }
        case "item/reasoning/summaryTextDelta", "item/reasoning/textDelta":
            guard let id = params["itemId"] as? String, let delta = params["delta"] as? String else { return }
            chat.upsert(id, kind: .thinking) { $0.text += delta }
        case "item/commandExecution/outputDelta", "item/fileChange/outputDelta":
            guard let id = params["itemId"] as? String, let delta = params["delta"] as? String, chat.has(id) else { return }
            chat.upsert(id, kind: .tool) { $0.output += delta }
        case "turn/started":
            turn = (params["turn"] as? [String: Any])?["id"] as? String
        case "turn/completed":
            let turn = params["turn"] as? [String: Any]
            if turn?["status"] as? String == "failed" {
                chat.fail(((turn?["error"] as? [String: Any])?["message"] as? String) ?? "The turn failed.")
            }
            self.turn = nil
            chat.finishTurn()
        case "error":
            if params["willRetry"] as? Bool != true {
                chat.fail(((params["error"] as? [String: Any])?["message"] as? String) ?? "Codex reported an error.")
            }
        default:
            break
        }
    }

    private func show(_ item: [String: Any], done: Bool) {
        guard let chat, let id = item["id"] as? String else { return }
        let status = item["status"] as? String
        let failed = status == "failed" || status == "declined"
        switch item["type"] as? String {
        case "agentMessage":
            chat.upsert(id, kind: .assistant) { $0.text = item["text"] as? String ?? $0.text }
        case "reasoning":
            let summary = (item["summary"] as? [String] ?? []).joined(separator: "\n\n")
            if !summary.isEmpty || chat.has(id) { chat.upsert(id, kind: .thinking) { if !summary.isEmpty { $0.text = summary } } }
        case "commandExecution", "fileChange", "mcpToolCall", "dynamicToolCall", "webSearch", "imageView":
            let (tool, verb, target, detail, output) = ToolLabel.codex(item, running: !done, failed: failed)
            chat.upsert(id, kind: .tool) { row in
                row.tool = tool
                row.verb = verb
                row.target = target
                row.detail = detail
                if let output, !output.isEmpty { row.output = output }
                row.running = !done
                row.failed = failed
            }
        default:
            break
        }
    }

    private func serverRequest(_ id: Any, _ method: String, _ params: [String: Any]) {
        guard let chat else { return }
        let respond: (Any) -> Void = { [weak self] result in
            self?.process?.send(["id": id, "result": result])
            self?.chat?.prompt = nil
        }
        switch method {
        case "item/commandExecution/requestApproval", "item/fileChange/requestApproval":
            let command = method.contains("command")
            let row = chat.items.last { $0.id == params["itemId"] as? String }
            // Offer what Codex says it accepts; older servers send no list.
            let decisions = params["availableDecisions"] as? [Any] ?? ["accept", "acceptForSession", "decline"]
            let options: [ChatPrompt.Option] = decisions.compactMap { decision in
                if let name = decision as? String {
                    switch name {
                    case "accept": return .init(label: "Allow", description: "", deny: false, reply: ["decision": name])
                    case "acceptForSession": return .init(label: "Allow for this session", description: "", deny: false, reply: ["decision": name])
                    case "decline": return .init(label: "Deny", description: "", deny: true, reply: ["decision": name])
                    case "cancel": return .init(label: decisions.contains { $0 as? String == "decline" } ? "Deny and stop" : "Deny",
                                                description: "", deny: true, reply: ["decision": name])
                    default: return nil
                    }
                }
                if let amendment = decision as? [String: Any], let rule = amendment["acceptWithExecpolicyAmendment"] as? [String: Any] {
                    let words = (rule["execpolicy_amendment"] as? [String] ?? []).joined(separator: " ")
                    return .init(label: "Always allow \(words)", description: "", deny: false, reply: ["decision": amendment])
                }
                return nil
            }
            let commandText = ToolLabel.unwrapShell(params["command"] as? String ?? row?.target ?? "")
            chat.prompt = ChatPrompt(
                id: "\(id)",
                title: (params["reason"] as? String) ?? (command ? "Run this command?" : "Apply these edits?"),
                detail: command ? commandText : (row?.detail ?? ""),
                options: options,
                answer: respond
            )
        default:
            // Elicitations and user-input requests this client does not draw.
            process?.send(["id": id, "error": ["code": -32601, "message": "Gizmate does not handle \(method)"]])
        }
    }
}

// MARK: - Tool rows

/// What a tool row says, in Orca's verbs (`native-chat-tool-line-label.ts`).
enum ToolLabel {
    private static let verbs: [String: (running: String, done: String, failed: String)] = [
        "run": ("Running", "Ran", "Ran"),
        "read": ("Reading", "Read", "Tried to read"),
        "edit": ("Editing", "Edited", "Tried to edit"),
        "search": ("Searching", "Searched", "Tried to search"),
        "list": ("Listing", "Listed", "Tried to list"),
        "fetch": ("Fetching", "Fetched", "Tried to fetch"),
        "web": ("Searching the web", "Searched the web", "Tried to search the web"),
        "plan": ("Updating the plan", "Updated the plan", "Updated the plan"),
        "task": ("Subagent", "Subagent", "Subagent"),
    ]

    private static func verb(_ category: String, running: Bool, failed: Bool) -> String {
        guard let set = verbs[category] else { return "" }
        return running ? set.running : failed ? set.failed : set.done
    }

    /// The finished form of a running verb.
    static func settle(_ verb: String, failed: Bool) -> String {
        for set in verbs.values where set.running == verb { return failed ? set.failed : set.done }
        return verb
    }

    static func unwrapShell(_ command: String) -> String {
        for prefix in ["/bin/zsh -lc ", "/bin/bash -lc ", "bash -lc ", "zsh -lc "] where command.hasPrefix(prefix) {
            var rest = String(command.dropFirst(prefix.count))
            if rest.count > 1, let first = rest.first, first == rest.last, first == "'" || first == "\"" { rest = String(rest.dropFirst().dropLast()) }
            return rest
        }
        return command
    }

    private static func file(_ path: Any?) -> String {
        guard let path = path as? String else { return "" }
        return (path as NSString).lastPathComponent
    }

    /// Claude Code's tools: verb, target, detail.
    static func claude(_ name: String, _ input: [String: Any], running: Bool, failed: Bool) -> (String, String, String) {
        let v = { (category: String) in verb(category, running: running, failed: failed) }
        switch name {
        case "Bash":
            let command = input["command"] as? String ?? ""
            return (v("run"), command.components(separatedBy: "\n").first ?? command, command)
        case "Read":
            return (v("read"), file(input["file_path"]), input["file_path"] as? String ?? "")
        case "Edit", "MultiEdit":
            let edits = input["edits"] as? [[String: Any]] ?? [input]
            let diff = edits.map { edit in
                let old = (edit["old_string"] as? String ?? "").split(separator: "\n", omittingEmptySubsequences: false).map { "-" + $0 }
                let new = (edit["new_string"] as? String ?? "").split(separator: "\n", omittingEmptySubsequences: false).map { "+" + $0 }
                return (old + new).joined(separator: "\n")
            }.joined(separator: "\n…\n")
            return (v("edit"), file(input["file_path"]), diff)
        case "Write":
            let content = (input["content"] as? String ?? "").split(separator: "\n", omittingEmptySubsequences: false).map { "+" + $0 }
            return (v("edit"), file(input["file_path"]), content.joined(separator: "\n"))
        case "NotebookEdit":
            return (v("edit"), file(input["notebook_path"]), input["new_source"] as? String ?? "")
        case "Grep", "Glob":
            return (v("search"), input["pattern"] as? String ?? "", pretty(input))
        case "LS":
            return (v("list"), file(input["path"]), input["path"] as? String ?? "")
        case "WebFetch":
            return (v("fetch"), input["url"] as? String ?? "", input["prompt"] as? String ?? "")
        case "WebSearch":
            return (v("web"), input["query"] as? String ?? "", "")
        case "TodoWrite":
            let todos = input["todos"] as? [[String: Any]] ?? []
            let current = todos.first { $0["status"] as? String == "in_progress" }?["content"] as? String ?? ""
            let list = todos.map { todo in
                let mark = ["completed": "[x]", "in_progress": "[-]"][todo["status"] as? String ?? ""] ?? "[ ]"
                return "\(mark) \(todo["content"] as? String ?? "")"
            }
            return (v("plan"), current, list.joined(separator: "\n"))
        case "Task", "Agent":
            return (v("task"), input["description"] as? String ?? "", input["prompt"] as? String ?? "")
        default:
            // MCP tools are mcp__server__tool; Orca names them server.tool.
            let parts = name.components(separatedBy: "__")
            let title = parts.count >= 3 && parts[0] == "mcp" ? "\(parts[1]).\(parts[2...].joined(separator: "__"))" : name
            return (title, "", pretty(input))
        }
    }

    /// Codex's items: tool name, verb, target, detail, output.
    static func codex(_ item: [String: Any], running: Bool, failed: Bool) -> (String, String, String, String, String?) {
        let v = { (category: String) in verb(category, running: running, failed: failed) }
        switch item["type"] as? String {
        case "commandExecution":
            let command = unwrapShell(item["command"] as? String ?? "")
            return ("Bash", v("run"), command.components(separatedBy: "\n").first ?? command, command, item["aggregatedOutput"] as? String)
        case "fileChange":
            let changes = item["changes"] as? [[String: Any]] ?? []
            let names = changes.map { file($0["path"]) }.joined(separator: ", ")
            let diff = changes.map { "\($0["path"] as? String ?? "")\n\($0["diff"] as? String ?? "")" }.joined(separator: "\n\n")
            return ("Edit", v("edit"), names, diff, nil)
        case "webSearch":
            return ("WebSearch", v("web"), item["query"] as? String ?? "", "", nil)
        case "mcpToolCall":
            let title = "\(item["server"] as? String ?? "mcp").\(item["tool"] as? String ?? "tool")"
            let result = item["result"].map { pretty($0) } ?? ((item["error"] as? [String: Any])?["message"] as? String)
            return (title, title, "", pretty(item["arguments"]), result)
        case "imageView":
            return ("Image", v("read"), file(item["path"]), item["path"] as? String ?? "", nil)
        default:
            let title = item["tool"] as? String ?? "Tool"
            return (title, title, "", pretty(item["arguments"]), nil)
        }
    }
}
