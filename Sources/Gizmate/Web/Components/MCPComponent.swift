import AppKit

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

    /// Sets or removes one connection, from the Providers page: the next call starts over and settings.json follows.
    @MainActor
    static func set(_ name: String, _ connection: MCPConnection?) {
        var connections = all()
        connections[name] = connection
        try? save(connections)
        // A new key or none: the answers kept for the old one go with it.
        MCPApprovals.forget(name)
        MCPComponent.forget()
        SettingsFile.shared.scheduleWrite()
    }
}

/// Answers the person kept with "Don't ask again" when a server asked mid-call, by server and by
/// question ("Allow INSTAGRAM_LIST_ALL_CONVERSATIONS on instagram_x?" names the tool and the account).
enum MCPApprovals {
    private static var file: URL { KeychainStore.storageDirectory.appending(path: "mcp-approvals.json") }

    private static func all() -> [String: [String: [String: Any]]] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: [String: [String: Any]]] ?? [:]
    }

    private static func save(_ all: [String: [String: [String: Any]]]) {
        guard let data = try? JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: file, options: .atomic)
    }

    static func answer(_ server: String, _ question: String) -> [String: Any]? { all()[server]?[question] }
    static func count(_ server: String) -> Int { all()[server]?.count ?? 0 }

    static func keep(_ server: String, _ question: String, _ answer: [String: Any]) {
        var everything = all()
        everything[server, default: [:]][question] = answer
        save(everything)
    }

    static func forget(_ server: String) {
        var everything = all()
        guard everything.removeValue(forKey: server) != nil else { return }
        save(everything)
    }
}

/// A service the Providers page offers by name, where a person pastes their own key.
struct MCPPreset {
    let name: String
    let title: String
    let about: String
    let url: String
    /// The header the key goes in; nil sends it as a Bearer.
    let header: String?
    let helpURL: URL
    /// A tool that needs the key, called to check one (treg answers the rest without a key).
    let probe: String?
    /// Where the person gets a key, in the key window's words.
    let steps: String

    func connection(_ key: String) -> MCPConnection { MCPConnection(url: url, auth: header.map { "\($0): \(key)" } ?? key) }

    /// The key a stored connection holds, without its header name or "Bearer ".
    static func key(in connection: MCPConnection?) -> String {
        guard let value = connection?.header?.value else { return "" }
        return value.hasPrefix("Bearer ") ? String(value.dropFirst(7)) : value
    }

    static func named(_ name: String) -> MCPPreset? { all.first { $0.name == name } }

    /// The key window for this service: true when a working key was saved.
    @MainActor
    func askForKey() async -> Bool {
        WebGizmos.shared.app?.isCloudSignInActive = true
        defer { WebGizmos.shared.app?.isCloudSignInActive = false }
        let preset = self
        let outcome = await CloudAPIKeyAlert.present(CloudAPIKeyAlert.Target(
            name: title, helpURL: helpURL, existing: Self.key(in: MCPConnection.all()[name]),
            note: "Paste your \(title) key. \(steps) The key stays on this Mac and goes only to \(title).",
            check: { await MCPComponent.check(preset.connection($0), as: preset.name, probe: preset.probe) },
            save: { MCPConnection.set(preset.name, preset.connection($0)) }
        ))
        if case .cancelled = outcome { return false }
        return true
    }

    static let all = [
        MCPPreset(name: "treg", title: "treg", about: "Live web data, and image, video and voice models, paid per call.",
                  url: "https://treg.to/mcp/", header: nil, helpURL: URL(string: "https://treg.to")!, probe: "balance",
                  steps: "Sign in at treg.to (Google, GitHub or an emailed code), add funds, and copy an API key from your dashboard. Calls are paid from your treg balance."),
        MCPPreset(name: "composio", title: "Composio", about: "Gmail, Slack, Notion, GitHub and hundreds more apps you sign in to at Composio.",
                  url: "https://connect.composio.dev/mcp", header: "x-consumer-api-key", helpURL: URL(string: "https://connect.composio.dev")!, probe: nil,
                  steps: "Sign in at connect.composio.dev and copy your API key. Apps like Gmail or Slack are signed in once at Composio, when a tool first asks."),
    ]
}

/// `gizmate.mcp`: a client for the Model Context Protocol over Streamable HTTP,
/// so a gizmo reaches every tool such a server offers by naming the connection.
enum MCPComponent: WebGizmoComponent {
    static let namespace = "mcp"

    static let js = """
        mcp: {
          servers: () => post('mcp.servers'),
          connect: (server) => post('mcp.connect', { server: String(server) }),
          tools: (server) => post('mcp.tools', { server: String(server) }),
          call: (server, tool, args) => post('mcp.call', { server: String(server), tool: String(tool), args: args || {} }),
        },
    """

    static let docs = """
    // MCP: the tools of another service (treg's live data and media models, Composio's apps, any MCP server) through
    // the connections in settings.json. A gizmo names the server and never holds its key
    mcp.servers(): Promise<string[]>                  // the connections set up; none yet means adding one to settings.json
    mcp.connect(server): Promise<boolean>             // treg or composio: opens Gizmate's key window, where the person pastes
        // their own key and is told where to get it; true once a working one is saved. For a "Connect treg…" button
        // A gizmo that calls one says so in gizmo.json, "needs": ["treg"], and switching it on in Tools asks for the key.
        // A call to treg or composio with no key asks the person by itself (outside a preview) and goes on once they save one
    mcp.tools(server): Promise<[{name, description, inputSchema, annotations?}]>
    mcp.call(server, tool, args?): Promise<{content: [{type, text?}], structuredContent?}>
        // a tool that fails rejects with its text. Most answer in content[0].text, often JSON to parse.
        // A preview runs only tools with annotations.readOnlyHint; any other is not performed and resolves null.
        // ~/Gizmos/.gizmate/connections/<server>.json lists each server's tools with their inputSchema: read it first.
        // To see a tool's real answer once, give the gizmo you are building a probe page that makes only that call
        // (nothing on load that captures, types or opens), place it in background, read the log, then put its page and
        // place back. Its real page in background would run for real. A second probe folder is one more thing to delete
    """

    static let protocolVersion = "2025-06-18"
    /// The session each connection's server gave at initialize ("" when it keeps none).
    private static var sessions: [String: String] = [:]
    private static var toolLists: [String: [[String: Any]]] = [:]
    private static var nextID = 0

    /// A connection changed in settings: its next call starts over, and its tools are listed again.
    static func forget() {
        sessions = [:]
        toolLists = [:]
        describeAll()
    }

    /// Each connection's tools as a file in ~/Gizmos/.gizmate/connections/, so an
    /// agent reads what a server offers the way it reads the README, without a probe gizmo.
    static func describeAll() {
        Task { @MainActor in
            let manager = FileManager.default
            let folder = WebGizmos.shared.root.appending(path: ".gizmate/connections")
            let connections = MCPConnection.all()
            try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            where connections[file.deletingPathExtension().lastPathComponent] == nil {
                try? manager.removeItem(at: file)
            }
            for name in connections.keys.sorted() {
                var listing: [String: Any] = ["server": name, "call": "gizmate.mcp.call('\(name)', tool, args)"]
                do { listing["tools"] = try await tools(name) } catch {
                    listing["error"] = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                }
                guard let data = try? JSONSerialization.data(withJSONObject: listing, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                else { continue }
                try? data.write(to: folder.appending(path: "\(name).json"), options: .atomic)
            }
        }
    }

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "servers":
            return MCPConnection.all().keys.sorted()
        case "connect":
            let server = call.string("server")
            guard let preset = MCPPreset.named(server) else {
                throw WebGizmo.Problem("mcp.connect: Gizmate asks for a key for \(MCPPreset.all.map(\.name).joined(separator: " or ")); another server goes in settings.json")
            }
            guard call.acts("ask for the \(preset.title) key") else { return false }
            return await preset.askForKey()
        case "tools":
            try await ensureKey(call.string("server"), call)
            return try await tools(call.string("server"))
        case "call":
            let server = call.string("server"), tool = call.string("tool")
            try await ensureKey(server, call)
            if call.preview {
                let readOnly = try await tools(server).first { $0["name"] as? String == tool }
                    .flatMap { ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool } ?? false
                guard readOnly || call.acts("mcp \(server).\(tool)") else { return NSNull() }
            }
            let result = try await request(server, "tools/call", ["name": tool, "arguments": call.args["args"] ?? [:]],
                                           asker: call.preview ? nil : call.instance.gizmo.name)
            if (result["isError"] as? Bool) == true {
                let text = (result["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n")
                throw WebGizmo.Problem("\(server).\(tool): \(text?.isEmpty == false ? text! : "failed")")
            }
            return result
        default:
            throw call.unknown()
        }
    }

    /// A tool on a connection, for Gizmate's own calls built on one (share.link through Composio's Drive).
    static func callTool(_ server: String, _ tool: String, _ arguments: [String: Any], asker: String?) async throws -> [String: Any] {
        if let preset = MCPPreset.named(server), MCPConnection.all()[server]?.auth == nil {
            guard await preset.askForKey() else { throw WebGizmo.Problem("\(preset.title) is not connected") }
        }
        let result = try await request(server, "tools/call", ["name": tool, "arguments": arguments], asker: asker)
        if (result["isError"] as? Bool) == true {
            let text = (result["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
            throw WebGizmo.Problem("\(server).\(tool): \(text.isEmpty ? "failed" : text)")
        }
        return result
    }

    /// treg or Composio called with no key: outside a preview the person gets the key window
    /// (what it is, where to get one) and the call goes on once they save one.
    private static func ensureKey(_ server: String, _ call: WebGizmoCall) async throws {
        guard let preset = MCPPreset.named(server), MCPConnection.all()[server]?.auth == nil else { return }
        if !call.preview, await preset.askForKey() { return }
        throw WebGizmo.Problem("\(preset.title) is not connected: the person adds their key when asked, or in Settings, Providers")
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
    /// Whether a key works: the server lists its tools with it, and a preset's probe tool answers without an error.
    static func check(_ connection: MCPConnection, as name: String, probe: String?) async -> APIKeyValidator.Outcome {
        sessions[name] = nil
        defer { sessions[name] = nil; toolLists[name] = nil }
        do {
            _ = try await request(name, "tools/list", [:], using: connection)
            guard let probe else { return .valid }
            let result = try await request(name, "tools/call", ["name": probe, "arguments": [:] as [String: Any]], using: connection)
            let text = (result["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined() ?? ""
            if (result["isError"] as? Bool) == true { return .invalid(reason: String(text.prefix(200))) }
            if let error = ((try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any])?["error"] as? String {
                return .invalid(reason: error)
            }
            return .valid
        } catch let error as URLError {
            return .networkUnreachable(detail: error.localizedDescription)
        } catch {
            return .invalid(reason: (error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }

    private static func request(_ server: String, _ method: String, _ params: [String: Any], using override: MCPConnection? = nil,
                                asker: String? = nil, retried: Bool = false) async throws -> [String: Any] {
        guard let connection = override ?? MCPConnection.all()[server] else {
            let names = MCPConnection.all().keys.sorted()
            if let preset = MCPPreset.named(server) {
                throw WebGizmo.Problem("\(preset.title) is not connected: mcp.connect('\(server)') asks the person for their key, or they add it in Settings, Providers")
            }
            throw WebGizmo.Problem("mcp: no connection \"\(server)\"" + (names.isEmpty
                ? ". Add one to settings.json: \"connections\": {\"\(server)\": {\"url\": \"https://...\", \"auth\": \"its key\"}}"
                : "; there are \(names.joined(separator: ", "))"))
        }
        if sessions[server] == nil {
            let (_, response) = try await post(connection, server, method: "initialize", params: [
                // Elicitation: the server may ask the person mid-call (Composio's "Allow GMAIL_FETCH_EMAILS?").
                "protocolVersion": protocolVersion, "capabilities": ["elicitation": [:] as [String: Any]],
                "clientInfo": ["name": "Gizmate", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"],
            ], session: nil)
            let session = response.value(forHTTPHeaderField: "Mcp-Session-Id") ?? ""
            _ = try await post(connection, server, method: "notifications/initialized", params: nil, session: session)
            sessions[server] = session
        }
        do {
            return try await post(connection, server, method: method, params: params, session: sessions[server], asker: asker).result
        } catch SessionGone.gone where !retried {
            sessions[server] = nil
            return try await request(server, method, params, using: override, asker: asker, retried: true)
        }
    }

    private enum SessionGone: Error { case gone }

    private static func httpRequest(_ connection: MCPConnection, _ server: String, session: String?, versioned: Bool,
                                    body: [String: Any]) throws -> URLRequest {
        guard let url = URL(string: connection.url) else { throw WebGizmo.Problem("connections.\(server): \(connection.url) is not a URL") }
        var request = URLRequest(url: url, timeoutInterval: 300)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let header = connection.header { request.setValue(header.value, forHTTPHeaderField: header.name) }
        if let session, !session.isEmpty { request.setValue(session, forHTTPHeaderField: "Mcp-Session-Id") }
        if versioned { request.setValue(protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func post(_ connection: MCPConnection, _ server: String, method: String, params: [String: Any]?,
                             session: String?, asker: String? = nil) async throws -> (result: [String: Any], response: HTTPURLResponse) {
        var body: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if let params { body["params"] = params }
        let notification = method.hasPrefix("notifications/")
        nextID += 1
        let id = nextID
        if !notification { body["id"] = id }
        let request = try httpRequest(connection, server, session: session, versioned: method != "initialize", body: body)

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
            // The server asking the person mid-call: answered on a request of its own, and the stream goes on.
            if line.hasPrefix("data:"), let asked = (try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8))) as? [String: Any],
               asked["method"] as? String == "elicitation/create", let askedID = asked["id"] {
                let answer = await elicit(asked["params"] as? [String: Any] ?? [:], server: server, asker: asker)
                let reply = try httpRequest(connection, server, session: session, versioned: true,
                                            body: ["jsonrpc": "2.0", "id": askedID, "result": answer])
                _ = try await URLSession.shared.data(for: reply)
                continue
            }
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

    /// A question already on screen: the same one asked again waits for its answer instead of a second window.
    private static var asking: [String: Task<[String: Any], Never>] = [:]

    /// What the server asked, put to the person once: an answer kept with "Don't ask again" is given
    /// without a window (a gizmo that polls Instagram asked every minute), and a question already on
    /// screen is not asked twice. With no one to ask (a preview, a key check) it is declined.
    static func elicit(_ params: [String: Any], server: String, asker: String?) async -> [String: Any] {
        guard let asker else { return ["action": "decline"] }
        let question = params["message"] as? String ?? ""
        if let kept = MCPApprovals.answer(server, question) { return kept }
        let key = server + "\n" + question
        if let open = asking[key] { return await open.value }
        let task = Task { await ask(params, server: server, asker: asker) }
        asking[key] = task
        defer { asking[key] = nil }
        return await task.value
    }

    /// One choice of up to four options is that many buttons (Composio: Allow once, Allow for this
    /// session, Deny); anything else is a small form; a url request opens the page.
    private static func ask(_ params: [String: Any], server: String, asker: String) async -> [String: Any] {
        let title = MCPPreset.named(server)?.title ?? server
        if params["mode"] as? String == "url", let link = (params["url"] as? String).flatMap(URL.init(string:)) {
            NSWorkspace.shared.open(link)
            return ["action": "accept"]
        }
        let properties = ((params["requestedSchema"] as? [String: Any])?["properties"] as? [String: Any] ?? [:])
            .sorted { $0.key < $1.key }
        let alert = NSAlert()
        alert.messageText = params["message"] as? String ?? "\(title) asks"
        alert.informativeText = "\(asker) is asking \(title)."
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't ask again"
        let question = params["message"] as? String ?? ""
        func kept(_ answer: [String: Any]) -> [String: Any] {
            if alert.suppressionButton?.state == .on { MCPApprovals.keep(server, question, answer) }
            return answer
        }
        NSApp.activate(ignoringOtherApps: true)
        if properties.count == 1, let field = properties[0].value as? [String: Any], let options = choices(field), (1...4).contains(options.count) {
            options.forEach { alert.addButton(withTitle: $0.title) }
            let picked = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            guard options.indices.contains(picked) else { return ["action": "cancel"] }
            return kept(["action": "accept", "content": [properties[0].key: options[picked].value]])
        }
        var read: [(String, () -> Any)] = []
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        for (key, value) in properties {
            let field = value as? [String: Any] ?? [:]
            let label = field["title"] as? String ?? key
            if let options = choices(field) {
                let popup = NSPopUpButton()
                popup.addItems(withTitles: options.map(\.title))
                stack.addArrangedSubview(NSTextField(labelWithString: label))
                stack.addArrangedSubview(popup)
                read.append((key, { options[max(0, popup.indexOfSelectedItem)].value }))
            } else if field["type"] as? String == "boolean" {
                let box = NSButton(checkboxWithTitle: label, target: nil, action: nil)
                box.state = (field["default"] as? Bool) == true ? .on : .off
                stack.addArrangedSubview(box)
                read.append((key, { box.state == .on }))
            } else {
                let text = NSTextField(string: field["default"].map { "\($0)" } ?? "")
                text.placeholderString = field["description"] as? String
                text.widthAnchor.constraint(equalToConstant: 260).isActive = true
                stack.addArrangedSubview(NSTextField(labelWithString: label))
                stack.addArrangedSubview(text)
                let number = ["number", "integer"].contains(field["type"] as? String ?? "")
                read.append((key, { number ? (Double(text.stringValue) ?? 0) as Any : text.stringValue }))
            }
        }
        if !read.isEmpty {
            stack.frame.size = stack.fittingSize
            alert.accessoryView = stack
        }
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Decline")
        guard alert.runModal() == .alertFirstButtonReturn else { return kept(["action": "decline"]) }
        return kept(["action": "accept", "content": Dictionary(uniqueKeysWithValues: read.map { ($0.0, $0.1()) })])
    }

    /// A field's options: `oneOf` of {const, title}, or `enum` with optional `enumNames`.
    static func choices(_ field: [String: Any]) -> [(title: String, value: Any)]? {
        if let one = field["oneOf"] as? [[String: Any]], !one.isEmpty {
            return one.compactMap { option in option["const"].map { (option["title"] as? String ?? "\($0)", $0) } }
        }
        guard let values = field["enum"] as? [Any], !values.isEmpty else { return nil }
        let names = field["enumNames"] as? [String]
        return values.enumerated().map { (names?[safe: $0.offset] ?? "\($0.element)", $0.element) }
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
