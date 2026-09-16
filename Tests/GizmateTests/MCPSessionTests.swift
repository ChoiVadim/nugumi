import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// The protocol without a socket: what a harness sends, what it gets back.
@MainActor
final class MCPSessionTests: XCTestCase {
    private struct Recorded: Equatable { let method: String; let params: GizmoValueV2 }
    private final class Stub {
        var calls: [Recorded] = []
        var reply: GizmoValueV2 = .array([.string("ok")])
        var failure: Error?
    }

    private func session(_ stub: Stub) -> MCPSession {
        MCPSession(serverInfo: .init(name: "gizmate", version: "9.9"), instructions: "rules") { method, params in
            stub.calls.append(.init(method: method, params: params))
            if let failure = stub.failure { throw failure }
            return stub.reply
        }
    }

    private func request(_ method: String, id: GizmoValueV2 = .number(1), params: GizmoValueV2? = nil) -> GizmoValueV2 {
        var object: [String: GizmoValueV2] = ["jsonrpc": .string("2.0"), "id": id, "method": .string(method)]
        if let params { object["params"] = params }
        return .object(object)
    }

    private func text(_ reply: GizmoValueV2?) -> String? {
        reply?["result"]?["content"]?.arrayValue?.first?["text"]?.stringValue
    }

    func testInitializeEchoesASupportedVersionAndDescribesTheServer() async {
        let session = session(Stub())
        let reply = await session.handle(request("initialize", params: .object([
            "protocolVersion": .string("2025-03-26"), "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("claude-code"), "version": .string("2")]),
        ])))
        XCTAssertEqual(reply?["id"], .number(1))
        XCTAssertEqual(reply?["result"]?["protocolVersion"], .string("2025-03-26"))
        XCTAssertEqual(reply?["result"]?["serverInfo"]?["name"], .string("gizmate"))
        XCTAssertEqual(reply?["result"]?["serverInfo"]?["version"], .string("9.9"))
        XCTAssertEqual(reply?["result"]?["instructions"], .string("rules"))
        XCTAssertEqual(reply?["result"]?["capabilities"]?["tools"]?["listChanged"], .bool(false))
        XCTAssertEqual(session.protocolVersion, "2025-03-26")
    }

    func testInitializeFallsBackToTheLatestVersionItSupports() async {
        let session = session(Stub())
        let reply = await session.handle(request("initialize", params: .object(["protocolVersion": .string("2031-01-01")])))
        XCTAssertEqual(reply?["result"]?["protocolVersion"], .string(MCPSession.supportedProtocolVersions.last!))
    }

    func testNotificationsGetNoReplyAndPingGetsAnEmptyObject() async {
        let session = session(Stub())
        let initialized = await session.handle(.object(["jsonrpc": .string("2.0"), "method": .string("notifications/initialized")]))
        XCTAssertNil(initialized)
        let noID = await session.handle(.object(["jsonrpc": .string("2.0"), "method": .string("ping")]))
        XCTAssertNil(noID, "a request without an id is a notification")
        let ping = await session.handle(request("ping", id: .string("p-1")))
        XCTAssertEqual(ping?["id"], .string("p-1"), "string ids are echoed as strings")
        XCTAssertEqual(ping?["result"], .object([:]))
    }

    func testToolsListIsTheCatalog() async {
        let session = session(Stub())
        let reply = await session.handle(request("tools/list", params: .object(["cursor": .string("ignored")])))
        let tools = reply?["result"]?["tools"]?.arrayValue
        XCTAssertEqual(tools?.count, MCPToolCatalog.tools.count)
        XCTAssertEqual(Set(tools?.compactMap { $0["name"]?.stringValue } ?? []), Set(MCPToolCatalog.tools.map(\.name)))
        XCTAssertNil(reply?["result"]?["nextCursor"])
    }

    func testToolsCallMapsTheNamePassesArgumentsAndWrapsTheResultAsText() async {
        let stub = Stub()
        stub.reply = .object(["revision": .number(3)])
        let session = session(stub)
        let reply = await session.handle(request("tools/call", id: .number(7), params: .object([
            "name": .string("gizmos_inspect"),
            "arguments": .object(["gizmoID": .string("user.explain")]),
        ])))
        XCTAssertEqual(stub.calls, [.init(method: "gizmos.inspect", params: .object(["gizmoID": .string("user.explain")]))])
        XCTAssertEqual(reply?["id"], .number(7))
        XCTAssertEqual(text(reply), #"{"revision":3}"#)
        XCTAssertEqual(reply?["result"]?["isError"], .bool(false))
        XCTAssertNil(reply?["result"]?["structuredContent"], "text only, like the sidecar")
    }

    func testMissingArgumentsMeansAnEmptyObject() async {
        let stub = Stub()
        let session = session(stub)
        _ = await session.handle(request("tools/call", params: .object(["name": .string("gizmos_list")])))
        XCTAssertEqual(stub.calls, [.init(method: "gizmos.list", params: .object([:]))])
    }

    func testCapabilitiesListCarriesTheManifestSchema() async throws {
        let stub = Stub()
        stub.reply = .object(["runtimes": .array([.string("python")])])
        let session = session(stub)
        let reply = await session.handle(request("tools/call", params: .object(["name": .string("capabilities_list")])))
        let decoded = try JSONDecoder().decode(GizmoValueV2.self, from: Data(text(reply)!.utf8))
        XCTAssertEqual(decoded["catalog"], stub.reply)
        XCTAssertEqual(decoded["manifestSchema"], try GizmoWireSchemaV2.value())
    }

    func testProtocolErrorsAreJSONRPCErrors() async {
        let stub = Stub()
        let session = session(stub)
        let unknownTool = await session.handle(request("tools/call", params: .object(["name": .string("gizmos_explode")])))
        XCTAssertEqual(unknownTool?["error"]?["code"], .number(-32602))
        let badArguments = await session.handle(request("tools/call", params: .object([
            "name": .string("gizmos_list"), "arguments": .string("nope"),
        ])))
        XCTAssertEqual(badArguments?["error"]?["code"], .number(-32602))
        let unknownMethod = await session.handle(request("resources/list"))
        XCTAssertEqual(unknownMethod?["error"]?["code"], .number(-32601))
        let batch = await session.handle(.array([request("ping")]))
        XCTAssertEqual(batch?["error"]?["code"], .number(-32600))
        XCTAssertEqual(batch?["id"], .null)
        let notJSONRPC = await session.handle(.object(["id": .number(4), "method": .string("ping")]))
        XCTAssertEqual(notJSONRPC?["error"]?["code"], .number(-32600))
        XCTAssertEqual(notJSONRPC?["id"], .number(4))
        XCTAssertEqual(MCPSession.parseErrorResponse()["error"]?["code"], .number(-32700))
        XCTAssertTrue(stub.calls.isEmpty, "no protocol error reached the host")
    }

    func testHostFailuresAreToolErrorsTheModelCanRead() async {
        let stub = Stub()
        stub.failure = GizmoPlatformError.permissionRequired("the global gizmo library")
        let session = session(stub)
        let reply = await session.handle(request("tools/call", params: .object(["name": .string("gizmos_activate")])))
        XCTAssertNil(reply?["error"])
        XCTAssertEqual(reply?["result"]?["isError"], .bool(true))
        XCTAssertEqual(text(reply), GizmoPlatformError.permissionRequired("the global gizmo library").localizedDescription)
    }

    func testDecodingErrorsNameTheFieldAndTheReason() throws {
        let json = #"{"schemaVersion":2,"id":"user.x","revision":"1","name":"X","origin":"user","operations":[],"colour":"red"}"#
        do {
            _ = try JSONDecoder().decode(GizmoManifestV2.self, from: Data(json.utf8))
            XCTFail("unknown field must be rejected")
        } catch {
            XCTAssertEqual(MCPSession.errorText(error), "$.colour: Unknown V2 field: colour")
        }
        XCTAssertEqual(MCPSession.errorText(CancellationError()), "Cancelled")
    }

    func testRequestKeysKeepNumbersAndStringsApart() {
        XCTAssertEqual(MCPSession.requestKey(.number(1)), "n:1.0")
        XCTAssertEqual(MCPSession.requestKey(.string("1")), "s:1")
        XCTAssertNil(MCPSession.requestKey(nil))
        XCTAssertNil(MCPSession.requestKey(.null))
        XCTAssertTrue(MCPSession.isCancellation(.object(["method": .string("notifications/cancelled")])))
    }

    func testLineFramingRoundTrips() throws {
        let line = MCPSession.encodeLine(.object(["id": .number(1), "result": .object([:])]))
        XCTAssertEqual(line.last, 10, "newline-delimited")
        XCTAssertEqual(MCPSession.decodeLine(line.dropLast()), .object(["id": .number(1), "result": .object([:])]))
        XCTAssertNil(MCPSession.decodeLine(Data("{not json".utf8)))
        XCTAssertTrue(String(data: MCPSession.encodeLine(.string("a/b")), encoding: .utf8)!.contains("a/b"), "slashes are not escaped")
    }
}
