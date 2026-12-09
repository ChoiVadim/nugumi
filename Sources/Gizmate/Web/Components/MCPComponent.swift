import Foundation

/// A server another service runs for agents (treg, Composio, Supabase...),
/// set up once in settings.json under `connections`. The URL shows there; the
/// key is write-only, kept beside the provider keys, outside ~/Gizmos.
struct MCPConnection: Codable, Equatable {
    var url: String
    var auth: String?

    /// `auth` is a bare token (sent as a Bearer) or a whole header, `x-api-key: abc`.
    var header: (name: String, value: String)? {
        guard let auth, !auth.isEmpty else { return nil }
        if let colon = auth.firstIndex(of: ":"), case let name = auth[..<colon], name.first?.isLetter == true,
           name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) {
            return (String(name), auth[auth.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
        return ("Authorization", auth.hasPrefix("Bearer ") ? auth : "Bearer \(auth)")
    }

    static func allowed(_ url: String) -> Bool {
        guard let parts = URLComponents(string: url), let host = parts.host else { return false }
        return parts.scheme == "https" || (parts.scheme == "http" && ["127.0.0.1", "localhost"].contains(host))
    }

    private static var file: URL { KeychainStore.storageDirectory.appending(path: "mcp-connections.json") }

    static func all() -> [String: MCPConnection] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: MCPConnection].self, from: data)) ?? [:]
    }

    static func save(_ all: [String: MCPConnection]) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(all).write(to: file, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

/// `gizmate.mcp`: a client for the Model Context Protocol over Streamable HTTP,
/// so a gizmo reaches every tool such a server offers by naming the connection.
enum MCPComponent: WebGizmoComponent {
    static let namespace = "mcp"

    static let js = """
        mcp: {
          servers: () => post('mcp.servers'),
          tools: (server) => post('mcp.tools', { server: String(server) }),
          call: (server, tool, args) => post('mcp.call', { server: String(server), tool: String(tool), args: args || {} }),
        },
    """

    static let docs = """
    // MCP: the tools of another service (treg's live data and media models, Composio's apps, any MCP server) through
    // the connections in settings.json. A gizmo names the server and never holds its key
    mcp.servers(): Promise<string[]>                  // the connections set up; none yet means adding one to settings.json
    mcp.tools(server): Promise<[{name, description, inputSchema, annotations?}]>
    mcp.call(server, tool, args?): Promise<{content: [{type, text?}], structuredContent?}>
        // a tool that fails rejects with its text. Most answer in content[0].text, often JSON to parse.
        // A preview runs only tools with annotations.readOnlyHint; any other is not performed and resolves null
    """

    static let protocolVersion = "2025-06-18"
    /// The session each connection's server gave at initialize ("" when it keeps none).
    private static var sessions: [String: String] = [:]
    private static var toolLists: [String: [[String: Any]]] = [:]
    private static var nextID = 0

    /// A connection changed in settings: its next call starts over.
    static func forget() {
        sessions = [:]
        toolLists = [:]
    }

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "servers":
            return MCPConnection.all().keys.sorted()
        case "tools":
            return try await tools(call.string("server"))
        case "call":
            let server = call.string("server"), tool = call.string("tool")
            if call.preview {
                let readOnly = try await tools(server).first { $0["name"] as? String == tool }
                    .flatMap { ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool } ?? false
                guard readOnly || call.acts("mcp \(server).\(tool)") else { return NSNull() }
            }
            let result = try await request(server, "tools/call", ["name": tool, "arguments": call.args["args"] ?? [:]])
            if (result["isError"] as? Bool) == true {
                let text = (result["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n")
                throw WebGizmo.Problem("\(server).\(tool): \(text?.isEmpty == false ? text! : "failed")")
            }
            return result
        default:
            throw call.unknown()
        }
    }

    private static func tools(_ server: String) async throws -> [[String: Any]] {
        if let cached = toolLists[server] { return cached }
        var all: [[String: Any]] = [], cursor: String?
        repeat {
            let page = try await request(server, "tools/list", cursor.map { ["cursor": $0] } ?? [:])
            all += page["tools"] as? [[String: Any]] ?? []
            cursor = page["nextCursor"] as? String
        } while cursor != nil
        toolLists[server] = all
        return all
    }

    /// One JSON-RPC request, initializing the session first. A server that
    /// forgot the session (404) gets one fresh start.
    private static func request(_ server: String, _ method: String, _ params: [String: Any], retried: Bool = false) async throws -> [String: Any] {
        guard let connection = MCPConnection.all()[server] else {
            let names = MCPConnection.all().keys.sorted()
            throw WebGizmo.Problem("mcp: no connection \"\(server)\"" + (names.isEmpty
                ? ". Add one to settings.json: \"connections\": {\"\(server)\": {\"url\": \"https://...\", \"auth\": \"its key\"}}"
                : "; there are \(names.joined(separator: ", "))"))
        }
        if sessions[server] == nil {
            let (_, response) = try await post(connection, server, method: "initialize", params: [
                "protocolVersion": protocolVersion, "capabilities": [:] as [String: Any],
                "clientInfo": ["name": "Gizmate", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"],
            ], session: nil)
            let session = response.value(forHTTPHeaderField: "Mcp-Session-Id") ?? ""
            _ = try await post(connection, server, method: "notifications/initialized", params: nil, session: session)
            sessions[server] = session
        }
        do {
            return try await post(connection, server, method: method, params: params, session: sessions[server]).result
        } catch SessionGone.gone where !retried {
            sessions[server] = nil
            return try await request(server, method, params, retried: true)
        }
    }

    private enum SessionGone: Error { case gone }

    private static func post(_ connection: MCPConnection, _ server: String, method: String, params: [String: Any]?,
                             session: String?) async throws -> (result: [String: Any], response: HTTPURLResponse) {
        guard let url = URL(string: connection.url) else { throw WebGizmo.Problem("connections.\(server): \(connection.url) is not a URL") }
        var request = URLRequest(url: url, timeoutInterval: 300)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let header = connection.header { request.setValue(header.value, forHTTPHeaderField: header.name) }
        if let session, !session.isEmpty { request.setValue(session, forHTTPHeaderField: "Mcp-Session-Id") }
        if method != "initialize" { request.setValue(protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version") }
        var body: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if let params { body["params"] = params }
        let notification = method.hasPrefix("notifications/")
        nextID += 1
        let id = nextID
        if !notification { body["id"] = id }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, raw) = try await URLSession.shared.bytes(for: request)
        guard let response = raw as? HTTPURLResponse else { throw WebGizmo.Problem("\(server): no HTTP response") }
        if response.statusCode == 404, session?.isEmpty == false { throw SessionGone.gone }
        if [401, 403].contains(response.statusCode) {
            throw WebGizmo.Problem("\(server) refused the key (HTTP \(response.statusCode)). Set connections.\(server).auth in settings.json")
        }
        if notification { return ([:], response) }
        var lines: [String] = []
        for try await line in bytes.lines {
            lines.append(line)
            // A stream can stay open after the answer, so stop at it.
            if let message = message(id: id, in: [line]) { return (try unwrap(message, server), response) }
        }
        guard (200..<300).contains(response.statusCode) else {
            throw WebGizmo.Problem("\(server): HTTP \(response.statusCode) \(lines.joined(separator: " ").prefix(300))")
        }
        guard let message = message(id: id, in: [lines.joined(separator: "\n")]) else {
            throw WebGizmo.Problem("\(server) sent no answer to \(method)")
        }
        return (try unwrap(message, server), response)
    }

    /// The JSON-RPC answer to `id` in a JSON body or in an event stream's `data:` lines.
    static func message(id: Int, in chunks: [String]) -> [String: Any]? {
        for chunk in chunks {
            let text = chunk.hasPrefix("data:") ? String(chunk.dropFirst(5)) : chunk
            guard let data = text.data(using: .utf8),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  (object["id"] as? NSNumber)?.intValue == id
            else { continue }
            return object
        }
        return nil
    }

    private static func unwrap(_ message: [String: Any], _ server: String) throws -> [String: Any] {
        if let error = message["error"] as? [String: Any] {
            throw WebGizmo.Problem("\(server): \(error["message"] as? String ?? "error \(error["code"] ?? "")")")
        }
        return message["result"] as? [String: Any] ?? [:]
    }
}
