import XCTest
import GizmateToolAgentCore
@testable import Gizmate

@MainActor
final class AgentCoreTransportTests: XCTestCase {
    func testJSONLReaderContinuesWhilePromptWaitsForHostAndQuestion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("controlled.mjs")
        try #"""
        import {createInterface} from 'node:readline';
        const emit = value => process.stdout.write(JSON.stringify(value)+'\n');
        let prompt;
        createInterface({input:process.stdin}).on('line',line=>{
          const frame=JSON.parse(line);
          if(frame.type==='open') emit({type:'response',requestID:frame.requestID,result:{}});
          if(frame.type==='prompt') {
            prompt=frame.requestID;
            emit({type:'tool',id:'catalog',name:'gizmos_list',status:'running'});
            emit({type:'host_request',requestID:'catalog',method:'gizmos.list',params:{}});
          }
          if(frame.type==='host_response' && frame.requestID==='catalog') {
            emit({type:'tool',id:'catalog',name:'gizmos_list',status:'completed',result:frame.result});
            emit({type:'tool',id:'question',name:'ask_user',status:'running'});
            emit({type:'host_request',requestID:'question',method:'ask_user',params:{questions:[{question:'Which source?',options:['Local notes','Web']},{question:'Which format?',options:['Brief','Detailed']}]}});
          }
          if(frame.type==='host_response' && frame.requestID==='question') {
            if(frame.error) {
              emit({type:'tool',id:'question',name:'ask_user',status:'failed',result:{content:[{type:'text',text:frame.error}]}});
              emit({type:'response',requestID:prompt,error:frame.error});
            }
            else {
              const outputs={report:frame.result.answers.join(' / '),count:2};
              emit({type:'text',delta:'Complete'});
              emit({type:'outputs',value:outputs});
              emit({type:'response',requestID:prompt,result:{outputs}});
            }
          }
          if(frame.type==='cancel') {
            emit({type:'response',requestID:prompt,error:'Cancelled'});
            emit({type:'response',requestID:frame.requestID,result:{}});
          }
        });
        """#.write(to: script, atomically: true, encoding: .utf8)
        let node = try ToolAgentRuntimeLocation.resolve(entry: "core-agent-service.mjs").node
        var methods: [String] = []
        let service = AgentCoreService(dataRoot: root, host: { method, _, _ in
            methods.append(method)
            return .array([.object(["id": .string("example")])])
        }, runtime: .init(node: node, agent: script))
        let conversation = service.conversation(id: "transport")
        let sending = Task { await conversation.send("Research", modelID: "gpt-oss:20b") }
        for _ in 0..<200 where conversation.pendingQuestion == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(service.conversation(id: "transport") === conversation)
        XCTAssertEqual(conversation.pendingQuestion?.questions, ["Which source?", "Which format?"])
        XCTAssertEqual(conversation.pendingQuestion?.items.map(\.options), [["Local notes", "Web"], ["Brief", "Detailed"]])
        XCTAssertTrue(conversation.isRunning)
        XCTAssertNotNil(conversation.runningSince)
        XCTAssertEqual(methods, ["gizmos.list"])
        await conversation.answer(["Local notes"])
        XCTAssertEqual(conversation.pendingQuestion?.id, "question")
        XCTAssertEqual(conversation.pendingQuestion?.current?.question, "Which format?")
        XCTAssertNil(conversation.outputs)
        XCTAssertFalse(conversation.messages.contains(where: { $0.text == "Local notes" }))
        await service.conversation(id: "transport").answer(["Brief"])
        await sending.value
        XCTAssertNil(conversation.error)
        XCTAssertFalse(conversation.isRunning)
        XCTAssertNil(conversation.runningSince)
        XCTAssertEqual(conversation.outputs?["count"], .number(2))
        XCTAssertEqual(conversation.outputs?["report"], .string("Local notes / Brief"))
        XCTAssertEqual(conversation.events.first?.status, "completed")
        let cancelled = Task { await conversation.send("Again", modelID: "gpt-oss:20b") }
        for _ in 0..<200 where conversation.pendingQuestion == nil { try await Task.sleep(for: .milliseconds(10)) }
        conversation.cancel()
        await cancelled.value
        XCTAssertNil(conversation.pendingQuestion)
        XCTAssertFalse(conversation.isRunning)
        XCTAssertNil(conversation.runningSince)
        XCTAssertEqual(conversation.error, "Cancelled")
        for _ in 0..<200 where conversation.events.first(where: { $0.id == "question" })?.status != "failed" { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(conversation.events.first(where: { $0.id == "question" })?.result?["content"]?.arrayValue?.first?["text"], .string("Cancelled"))
        XCTAssertEqual(AgentCoreConversation.errorMessage(AgentCoreError.failure("Specific host failure")), "Specific host failure")
        let interrupted = Task { await conversation.send("Clear while running", modelID: "gpt-oss:20b") }
        for _ in 0..<200 where conversation.pendingQuestion == nil { try await Task.sleep(for: .milliseconds(10)) }
        await conversation.clear()
        await interrupted.value
        XCTAssertTrue(conversation.messages.isEmpty)
        XCTAssertTrue(conversation.events.isEmpty)
        XCTAssertNil(conversation.error)
    }

    func testUnexpectedSidecarExitReportsStatusReasonAndRedactedBoundedStderr() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("crash.mjs")
        try #"""
        import {createInterface} from 'node:readline';
        const emit = value => process.stdout.write(JSON.stringify(value)+'\n');
        createInterface({input:process.stdin}).on('line',line=>{
          const frame=JSON.parse(line);
          if(frame.type==='open') emit({type:'response',requestID:frame.requestID,result:{}});
          if(frame.type==='prompt') {
            process.stderr.write('api_key=credential-start-'+'x'.repeat(6000)+'\n fatal api_key=super-secret-value\n');
            process.exit(37);
          }
        });
        """#.write(to: script, atomically: true, encoding: .utf8)
        let node = try ToolAgentRuntimeLocation.resolve(entry: "core-agent-service.mjs").node
        let conversation = AgentCoreConversation(id: "crash", instruction: nil, dataRoot: root, host: { _, _, _ in .null }, runtime: .init(node: node, agent: script))

        await conversation.send("Crash", modelID: "gpt-oss:20b")

        let message = try XCTUnwrap(conversation.error)
        XCTAssertTrue(message.contains("exited with status 37"), message)
        XCTAssertTrue(message.contains("api_key=[REDACTED]"), message)
        XCTAssertTrue(message.contains("stderr line omitted"), message)
        XCTAssertFalse(message.contains("credential-start"), message)
        XCTAssertFalse(message.contains(String(repeating: "x", count: 100)), message)
        XCTAssertFalse(message.contains("super-secret-value"), message)
        XCTAssertLessThan(message.utf8.count, 4_200, message)
        XCTAssertFalse(conversation.isRunning)
    }

    func testRapidSidecarTerminationRetainsFinalStderrAcrossRepeatedRuns() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("rapid-crash.mjs")
        try #"""
        import {createInterface} from 'node:readline';
        const emit = value => process.stdout.write(JSON.stringify(value)+'\n');
        createInterface({input:process.stdin}).on('line',line=>{
          const frame=JSON.parse(line);
          if(frame.type==='open') emit({type:'response',requestID:frame.requestID,result:{}});
          if(frame.type==='prompt') {
            process.stderr.write('final-stderr-marker');
            process.exit(47);
          }
        });
        """#.write(to: script, atomically: true, encoding: .utf8)
        let node = try ToolAgentRuntimeLocation.resolve(entry: "core-agent-service.mjs").node

        for run in 0..<12 {
            let conversation = AgentCoreConversation(id: "rapid-crash-\(run)", instruction: nil, dataRoot: root, host: { _, _, _ in .null }, runtime: .init(node: node, agent: script))
            await conversation.send("Crash", modelID: "gpt-oss:20b")
            XCTAssertTrue(conversation.error?.contains("final-stderr-marker") == true, conversation.error ?? "missing diagnostic")
        }
    }
}
