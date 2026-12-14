import Foundation

/// `gizmate.composio`: which of the person's apps are connected in their
/// Composio account, and the sign-in link that connects one. The screens
/// around them are `gizmate.ui.connect`, so every gizmo connects the same way.
enum ComposioComponent: WebGizmoComponent {
    static let namespace = "composio"

    static let js = """
        composio: {
          accounts: (toolkits) => post('composio.accounts', { toolkits: [].concat(toolkits).map(String) }),
          link: (toolkit) => post('composio.link', { toolkit: String(toolkit) }),
        },
    """

    static let docs = """
    // Composio apps (Gmail, Instagram, X, Slack...): connected once in the person's Composio account, then used through
    // mcp.call('composio', ...). ui.connect(toolkit, ...) is the whole connect screen; these are its parts
    composio.accounts(toolkits): Promise<{[toolkit]: {connected, account, status}}>   // account: the email, workspace or
        // username of the default one; status: 'active', 'expired'..., 'none', or 'nokey' while the person has no
        // Composio key (never asked for here). Runs in a preview too
    composio.link(toolkit): Promise<url | null>   // a sign-in link that connects it; null in a preview
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "accounts":
            let toolkits = (call.args["toolkits"] as? [String] ?? []).filter { !$0.isEmpty }
            guard !toolkits.isEmpty else { throw WebGizmo.Problem("composio.accounts: toolkits, like ['gmail']") }
            // With no Composio key nothing is asked here: 'nokey', and ui.connect offers to add one.
            if MCPConnection.all()["composio"]?.auth == nil {
                return Dictionary(uniqueKeysWithValues: toolkits.map { ($0, ["connected": false, "account": "", "status": "nokey"]) })
            }
            let results = try await manage(toolkits.map { ["name": $0, "action": "list"] }, asker: call.preview ? nil : call.instance.gizmo.name)
            return Dictionary(uniqueKeysWithValues: toolkits.map { ($0, summary(results[$0] as? [String: Any])) })
        case "link":
            let toolkit = call.string("toolkit")
            guard !toolkit.isEmpty else { throw WebGizmo.Problem("composio.link: a toolkit, like 'gmail'") }
            guard call.acts("ask Composio to connect \(toolkit)") else { return NSNull() }
            let results = try await manage([["name": toolkit, "action": "add"]], asker: call.instance.gizmo.name)
            guard let url = link(in: results[toolkit]) else {
                let entry = results[toolkit] as? [String: Any]
                throw WebGizmo.Problem("composio.link: \(entry?["error"] as? String ?? entry?["message"] as? String ?? "Composio gave no sign-in link for \(toolkit)")")
            }
            return url
        default:
            throw call.unknown()
        }
    }

    private static let none: [String: Any] = ["connected": false, "account": "", "status": "none"]

    /// COMPOSIO_MANAGE_CONNECTIONS, unwrapped to its per-toolkit results.
    private static func manage(_ toolkits: [[String: String]], asker: String?) async throws -> [String: Any] {
        let result = try await MCPComponent.callTool("composio", "COMPOSIO_MANAGE_CONNECTIONS", ["toolkits": toolkits], asker: asker)
        let text = (result["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined() ?? ""
        guard let json = (result["structuredContent"] as? [String: Any])
                ?? (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else {
            throw WebGizmo.Problem("Composio answered in a way Gizmate does not read")
        }
        if json["successful"] as? Bool == false { throw WebGizmo.Problem(json["error"] as? String ?? "Composio refused") }
        return ((json["data"] as? [String: Any])?["results"] as? [String: Any]) ?? [:]
    }

    /// Connected or not, and one line that says which account: an email, a workspace, a team, a username.
    static func summary(_ entry: [String: Any]?) -> [String: Any] {
        let accounts = entry?["accounts"] as? [[String: Any]] ?? []
        let active = accounts.filter { ($0["status"] as? String)?.lowercased() == "active" }
        guard let chosen = active.first(where: { $0["is_default"] as? Bool == true }) ?? active.first ?? accounts.first else { return none }
        let info = chosen["user_info"] as? [String: Any] ?? [:]
        func s(_ k: String) -> String { info[k] as? String ?? "" }
        let summaryLine = s("summary").contains("@") ? s("summary") : ""
        let account = [s("emailAddress"), s("email"), s("workspace_name"), s("team"), summaryLine, s("username"), s("name"),
                       chosen["alias"] as? String ?? ""].first { !$0.isEmpty } ?? ""
        return ["connected": !active.isEmpty, "account": account, "status": (chosen["status"] as? String ?? "none").lowercased()]
    }

    /// The first web link anywhere in a result: Composio names it differently by toolkit.
    static func link(in value: Any?) -> String? {
        if let s = value as? String { return s.hasPrefix("https://") || s.hasPrefix("http://") ? s : nil }
        if let d = value as? [String: Any] {
            for key in ["redirect_url", "redirectUrl", "url", "link"] { if let found = link(in: d[key]) { return found } }
            for v in d.values { if let found = link(in: v) { return found } }
        }
        if let a = value as? [Any] { for v in a { if let found = link(in: v) { return found } } }
        return nil
    }
}
