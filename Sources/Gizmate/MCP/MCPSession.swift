import Foundation
import GizmateToolAgentCore

struct MCPServerInfo: Equatable, Sendable {
    let name: String
    let version: String
}

/// One host call on behalf of the MCP session: the dotted method and its
/// arguments, exactly what `GizmoHostTools.handle` takes minus the session.
typealias MCPHostCall = @MainActor (_ method: String, _ params: GizmoValueV2) async throws -> GizmoValueV2

/// The MCP protocol over one connection, with no transport in it: a JSON-RPC
/// message in, a reply out (or nothing, for a notification). Everything a
/// harness can send is answered here; the socket server only frames lines
/// and owns tasks. Kept pure so the whole protocol is unit-testable.
@MainActor
final class MCPSession {
    /// Every external agent shares this session. Grants (attached artifacts,
    /// staged drafts) are keyed and persisted by session, so a per-connection
    /// id would lose a staged draft on every harness restart.
    static let sessionID = "mcp"

    /// Oldest first. The tools subset used here is the same in all of them;
    /// a requested version on this list is echoed, anything else gets the last.
    static let supportedProtocolVersions = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]

    private let serverInfo: MCPServerInfo
    private let instructions: String
    private let tools: [MCPToolDefinition]
    private let host: MCPHostCall
    private(set) var protocolVersion: String?

    init(
        serverInfo: MCPServerInfo,
        instructions: String = MCPInstructions.text,
        tools: [MCPToolDefinition] = MCPToolCatalog.tools,
        host: @escaping MCPHostCall
    ) {
        self.serverInfo = serverInfo
        self.instructions = instructions
        self.tools = tools
        self.host = host
    }

    // MARK: Framing helpers for the transport

    static func decodeLine(_ line: Data) -> GizmoValueV2? {
        try? JSONDecoder().decode(GizmoValueV2.self, from: line)
    }

    static func encodeLine(_ reply: GizmoValueV2) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        var data = (try? encoder.encode(reply)) ?? Data("{}".utf8)
        data.append(10)
        return data
    }

    static func parseErrorResponse() -> GizmoValueV2 {
        errorResponse(id: .null, code: -32700, message: "Parse error: expected one JSON-RPC message per line")
    }

    /// A stable key for an in-flight request, so `notifications/cancelled`
    /// (which carries the same id) can find its task. Numbers and strings are
    /// distinct ids in JSON-RPC, so the prefix keeps `1` and `"1"` apart.
    static func requestKey(_ id: GizmoValueV2?) -> String? {
        switch id {
        case .number(let value)?: return "n:\(value)"
        case .string(let value)?: return "s:\(value)"
        default: return nil
        }
    }

    static func isCancellation(_ message: GizmoValueV2) -> Bool {
        message["method"]?.stringValue == "notifications/cancelled"
    }

    // MARK: Dispatch

    /// Never throws: every failure is a JSON-RPC error object or, for a tool
    /// that ran and failed, an `isError` result the model can act on.
    func handle(_ message: GizmoValueV2) async -> GizmoValueV2? {
        guard let object = message.objectValue else {
            return Self.errorResponse(id: .null, code: -32600, message: "Expected a single JSON-RPC request object; batches are not supported")
        }
        let id = object["id"]
        guard object["jsonrpc"]?.stringValue == "2.0", let method = object["method"]?.stringValue else {
            return Self.errorResponse(id: id ?? .null, code: -32600, message: "Invalid request: jsonrpc 2.0 and method are required")
        }
        if method.hasPrefix("notifications/") { return nil }
        // A request without an id is a notification by definition; there is
        // nothing to answer it with.
        guard let id, id != .null else { return nil }
        let params = object["params"] ?? .object([:])
        switch method {
        case "initialize": return Self.response(id: id, result: initialize(params))
        case "ping": return Self.response(id: id, result: .object([:]))
        case "tools/list": return Self.response(id: id, result: .object(["tools": .array(tools.map(\.wire))]))
        case "tools/call": return await call(id: id, params: params)
        default: return Self.errorResponse(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func initialize(_ params: GizmoValueV2) -> GizmoValueV2 {
        let requested = params["protocolVersion"]?.stringValue
        let version = requested.flatMap { Self.supportedProtocolVersions.contains($0) ? $0 : nil }
            ?? Self.supportedProtocolVersions.last!
        protocolVersion = version
        return .object([
            "protocolVersion": .string(version),
            "capabilities": .object(["tools": .object(["listChanged": .bool(false)])]),
            "serverInfo": .object(["name": .string(serverInfo.name), "version": .string(serverInfo.version)]),
            "instructions": .string(instructions),
        ])
    }

    /// Protocol errors (-32602) only for a tool that does not exist or
    /// arguments that are not an object. Everything the host throws — a
    /// missing gizmoID, a stale revision, a manifest field that is not in the
    /// schema — comes back as an `isError` result, because that is the text a
    /// model can read and repair against; a JSON-RPC error is one it cannot.
    private func call(id: GizmoValueV2, params: GizmoValueV2) async -> GizmoValueV2 {
        let name = params["name"]?.stringValue ?? ""
        guard let tool = tools.first(where: { $0.name == name }) else {
            return Self.errorResponse(id: id, code: -32602, message: "Unknown tool: \(name)")
        }
        let arguments = params["arguments"] ?? .object([:])
        guard arguments.objectValue != nil else {
            return Self.errorResponse(id: id, code: -32602, message: "Tool arguments must be a JSON object")
        }
        do {
            let result = try await host(tool.method, arguments)
            let wrapped = MCPToolCatalog.wrap(method: tool.method, result: result)
            return Self.response(id: id, result: Self.toolResult(text: Self.json(wrapped), isError: false))
        } catch {
            return Self.response(id: id, result: Self.toolResult(text: Self.errorText(error), isError: true))
        }
    }

    // MARK: Shapes

    private static func response(id: GizmoValueV2, result: GizmoValueV2) -> GizmoValueV2 {
        .object(["jsonrpc": .string("2.0"), "id": id, "result": result])
    }

    private static func errorResponse(id: GizmoValueV2, code: Int, message: String) -> GizmoValueV2 {
        .object([
            "jsonrpc": .string("2.0"), "id": id,
            "error": .object(["code": .number(Double(code)), "message": .string(message)]),
        ])
    }

    /// Text only, as the sidecar does. `gizmos_list` returns an array, so
    /// `structuredContent` (an object by contract) cannot be added uniformly.
    private static func toolResult(text: String, isError: Bool) -> GizmoValueV2 {
        .object([
            "content": .array([.object(["type": .string("text"), "text": .string(text)])]),
            "isError": .bool(isError),
        ])
    }

    private static func json(_ value: GizmoValueV2) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
    }

    /// `DecodingError.localizedDescription` is "The data couldn't be read
    /// because it isn't in the correct format." — the coding path and the
    /// real reason ("Unknown V2 field: foo") live in its context. The sidecar
    /// never needed this because its prompt pinned the schema; a harness only
    /// has what this text says.
    static func errorText(_ error: Error) -> String {
        if error is CancellationError { return "Cancelled" }
        guard let decoding = error as? DecodingError else { return error.localizedDescription }
        let context: DecodingError.Context
        var path: [CodingKey]
        switch decoding {
        case .dataCorrupted(let value): context = value; path = value.codingPath
        case .keyNotFound(let key, let value): context = value; path = value.codingPath + [key]
        case .typeMismatch(_, let value): context = value; path = value.codingPath
        case .valueNotFound(_, let value): context = value; path = value.codingPath
        @unknown default: return error.localizedDescription
        }
        let location = path.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        return location.isEmpty ? context.debugDescription : "\(location): \(context.debugDescription)"
    }
}
