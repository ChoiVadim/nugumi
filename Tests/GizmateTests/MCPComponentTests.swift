import XCTest
@testable import Gizmate

/// `gizmate.mcp`'s parts that need no server: how a key becomes a header, which
/// URLs a connection takes, and finding the answer in a body or an event stream.
final class MCPComponentTests: XCTestCase {
    func testAuthIsABearerOrAWholeHeader() {
        XCTAssertEqual(MCPConnection(url: "", auth: "abc.def").header?.value, "Bearer abc.def")
        XCTAssertEqual(MCPConnection(url: "", auth: "Bearer abc").header?.value, "Bearer abc")
        let header = MCPConnection(url: "", auth: "x-api-key: k1").header
        XCTAssertEqual(header?.name, "x-api-key")
        XCTAssertEqual(header?.value, "k1")
        XCTAssertNil(MCPConnection(url: "", auth: nil).header)
    }

    func testOnlyHTTPSOrThisMac() {
        XCTAssertTrue(MCPConnection.allowed("https://treg.to/mcp/"))
        XCTAssertTrue(MCPConnection.allowed("http://127.0.0.1:8080/mcp"))
        XCTAssertFalse(MCPConnection.allowed("http://example.com/mcp"))
        XCTAssertFalse(MCPConnection.allowed("treg"))
    }

    @MainActor
    func testFindsTheAnswerByID() {
        let stream = ["event: message", "data: {\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\"}",
                      "data: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"tools\":[]}}"]
        XCTAssertNotNil(MCPComponent.message(id: 7, in: stream)?["result"])
        XCTAssertNil(MCPComponent.message(id: 8, in: stream))
        XCTAssertNotNil(MCPComponent.message(id: 3, in: ["{\n \"jsonrpc\": \"2.0\",\n \"id\": 3, \"result\": {}\n}"]))
    }

    /// `"needs"` in gizmo.json names the connections switching the gizmo on asks a key for.
    func testGizmoJSONNamesTheConnectionsItNeeds() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "needs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try #"{"name": "Place Lookup", "place": "ring", "needs": ["treg"]}"#.write(to: folder.appending(path: "gizmo.json"), atomically: true, encoding: .utf8)
        try "<p>".write(to: folder.appending(path: "index.html"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try WebGizmo.load(id: "place-lookup", folder: folder).needs, ["treg"])
        XCTAssertNotNil(MCPPreset.named("treg"))
        XCTAssertNil(MCPPreset.named("supabase"))
    }

    /// Composio's "Allow GMAIL_FETCH_EMAILS?" is one choice of three; with no one to ask it is declined.
    @MainActor
    func testElicitationReadsTheChoicesAndDeclinesWithNoOneToAsk() async {
        let decision: [String: Any] = ["type": "string", "oneOf": [
            ["const": "allow_once", "title": "Allow once"], ["const": "allow_session", "title": "Allow for this session"],
            ["const": "deny", "title": "Deny"],
        ]]
        XCTAssertEqual(MCPComponent.choices(decision)?.map(\.title), ["Allow once", "Allow for this session", "Deny"])
        XCTAssertEqual(MCPComponent.choices(["enum": ["a", "b"], "enumNames": ["A"]])?.map(\.title), ["A", "b"])
        XCTAssertNil(MCPComponent.choices(["type": "string"]))
        let answer = await MCPComponent.elicit(["message": "Allow?", "requestedSchema": ["properties": ["decision": decision]]],
                                               server: "composio", asker: nil)
        XCTAssertEqual(answer["action"] as? String, "decline")
    }

    /// "Don't ask again": the kept answer is given with no window, until the person asks for the question again.
    @MainActor
    func testAKeptAnswerIsGivenWithoutAsking() async {
        let server = "test-\(UUID().uuidString)"
        defer { MCPApprovals.forget(server) }
        MCPApprovals.keep(server, "Allow X?", ["action": "accept", "content": ["decision": "allow_session"]])
        let answer = await MCPComponent.elicit(["message": "Allow X?"], server: server, asker: "Instagram DMs")
        XCTAssertEqual((answer["content"] as? [String: Any])?["decision"] as? String, "allow_session")
        XCTAssertEqual(MCPApprovals.count(server), 1)
        MCPApprovals.forget(server)
        XCTAssertNil(MCPApprovals.answer(server, "Allow X?"))
    }
}

