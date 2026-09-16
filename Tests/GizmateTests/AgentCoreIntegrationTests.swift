import XCTest
import GizmateToolAgentCore
@testable import Gizmate

@MainActor
final class AgentCoreIntegrationTests: XCTestCase {
    func testWorkspaceMatchesNativeCoreAndRunAgentPreservesImagesAndReferences() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let runtime = try ToolAgentRuntimeLocation.resolve(entry: "core-agent-service.mjs")
        let coreURL = runtime.agent.deletingLastPathComponent().appendingPathComponent("core-agent.js")
        let encodedURL = String(decoding: try JSONEncoder().encode(coreURL.absoluteString), as: UTF8.self)
        let script = root.appendingPathComponent("integration.mjs")
        let source = #"""
        import {createInterface} from 'node:readline';
        const {CoreAgent} = await import(CORE_URL);
        const emit = value => process.stdout.write(JSON.stringify(value)+'\n');
        let core, openFrame;
        const input=createInterface({input:process.stdin});
        input.on('line',async line=>{
          const frame=JSON.parse(line);
          if(frame.type==='open') {
            openFrame=frame;
            emit({type:'host_request',requestID:'open-gate',method:'test.openGate',params:{}});
          }
          if(frame.type==='host_response' && frame.requestID==='open-gate') {
            core=await CoreAgent.create({dataRoot:openFrame.dataRoot,sessionID:openFrame.sessionID,model:openFrame.model,host:async()=>({}),emit:()=>{}});
            emit({type:'tool',id:'workspace',name:'workspace',status:'completed',result:{workspace:core.workspace}});
            emit({type:'transcript',messages:core.transcript()});
            emit({type:'response',requestID:openFrame.requestID,result:{}});
          }
          if(frame.type==='prompt') {
            const outputs={images:frame.images,prompt:frame.text,maxSteps:frame.maxSteps,reasoning:frame.reasoning};
            emit({type:'response',requestID:frame.requestID,result:{outputs}});
          }
        });
        input.on('close',()=>{void core?.dispose();});
        """#.replacingOccurrences(of: "CORE_URL", with: encodedURL)
        try source.write(to: script, atomically: true, encoding: .utf8)
        var observedImmediateMessage = false
        var conversation: AgentCoreConversation!
        let service = AgentCoreService(dataRoot: root, host: { method, _, _ in
            XCTAssertEqual(method, "test.openGate")
            observedImmediateMessage = conversation.messages.first?.role == "user"
            return .null
        }, runtime: .init(node: runtime.node, agent: script))
        conversation = service.conversation(id: "custom-image-agent", instruction: "Inspect the attached image")
        await conversation.updateConfiguration(.init(
            modelID: "gpt-oss:20b",
            reasoningEffort: .high,
            permissionMode: .workAnywhere,
            confirmBigActions: false
        ))
        let reference = GizmoArtifactReferenceV2(id: "image-artifact", revision: "revision-4", path: ["items", "2"])
        let attachment = AgentCoreAttachment(name: "Selected image", mimeType: "image/png", dataBase64: "aGVsbG8=", artifactReference: reference, gizmoID: "gizmo.inspect-image")
        let outputs = try await service.runAgent(sessionID: conversation.id, instruction: "Inspect the attached image", input: .string("Describe it"), modelID: "gpt-oss:20b", attachments: [attachment], maxSteps: 3, reasoning: "high")
        XCTAssertTrue(observedImmediateMessage)
        XCTAssertEqual(outputs["maxSteps"], .number(3))
        XCTAssertEqual(outputs["reasoning"], .string("high"))
        XCTAssertEqual(conversation.events.first?.result?["workspace"]?.stringValue, conversation.workspaceURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: conversation.workspaceURL.path))
        XCTAssertEqual(outputs["images"], .array([.object(["type": .string("image"), "data": .string("aGVsbG8="), "mimeType": .string("image/png")])]))
        let prompt = try XCTUnwrap(outputs["prompt"]?.stringValue)
        let metadataText = try XCTUnwrap(prompt.components(separatedBy: "\nAttached artifacts: ").last)
        let metadata = try JSONDecoder().decode([GizmoValueV2].self, from: Data(metadataText.utf8))
        XCTAssertEqual(metadata.first?["artifactReference"], try .init(encoding: reference))
        XCTAssertEqual(metadata.first?["gizmoID"], .string("gizmo.inspect-image"))
        XCTAssertEqual(conversation.messages.first?.attachments.first?.artifactReference, reference)
        XCTAssertNil(conversation.messages.first?.attachments.first?.dataBase64)
        await conversation.clear()
    }
}
