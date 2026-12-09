@testable import Gizmate
import XCTest

/// Home's chat against the real `claude` and `codex`: a turn that runs a
/// command, answers its approval, and ends with text. Network and signed-in
/// CLIs, so skipped unless GIZMATE_LIVE_CLI=1.
@MainActor
final class AgentChatLiveTests: XCTestCase {
    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GIZMATE_LIVE_CLI"] == "1", "set GIZMATE_LIVE_CLI=1")
        CLITools.readShellPATH()
    }

    func testClaude() async throws { try await turn(.claude, model: "haiku", effort: "low") }
    func testCodex() async throws { try await turn(.codex, effort: "low") }

    private func turn(_ agent: CodingAgent, model: String = "", effort: String = "") async throws {
        let chat = AgentChat.shared
        chat.switchAgent(agent)
        chat.check()
        try await wait { chat.setup != .checking }
        try XCTSkipUnless(chat.setup == .ready, "\(agent.title) is \(chat.setup)")
        chat.permission = .ask
        if !model.isEmpty { chat.pick(agent, model: model) }
        let before = chat.effort
        chat.setEffort(effort)
        defer { chat.setEffort(before) }
        chat.send("Use your shell to run exactly `touch /tmp/gizmate-probe.txt && echo gizmate-probe`, then reply with the single word DONE.")
        var approvals = 0
        try await wait(seconds: 180) {
            if let prompt = chat.prompt, let allow = prompt.options.first {
                approvals += 1
                prompt.answer(allow.reply)
            }
            return !chat.running
        }
        let tools = chat.items.filter { $0.kind == .tool }
        print("\(agent.title): approvals \(approvals), items \(chat.items.map { "\($0.kind) \($0.verb) \($0.target)" })")
        XCTAssertGreaterThan(approvals, 0, "a write outside the folder must ask in Ask mode")
        XCTAssertFalse(chat.items.contains { $0.kind == .thinking && $0.text.isEmpty })
        XCTAssertTrue(chat.items.filter { $0.kind == .error }.isEmpty, "\(chat.items.filter { $0.kind == .error }.map(\.text))")
        XCTAssertTrue(tools.contains { $0.output.contains("gizmate-probe") && !$0.running && $0.verb == "Ran" }, "\(tools)")
        XCTAssertTrue(chat.items.last { $0.kind == .assistant }?.text.contains("DONE") == true)
        chat.newChat()
    }

    private func wait(seconds: Double = 30, _ done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < deadline else { return XCTFail("timed out") }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
    }
}
