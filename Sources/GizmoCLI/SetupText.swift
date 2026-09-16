import Foundation

/// What `gizmo setup` prints: everything an agent needs to connect, in the
/// order it needs it. Written for the agent, not the person; the person only
/// pasted one line. A new client is a line here, not a screen anywhere.
enum SetupText {
    static func render(shim: String, socket: String?) -> String {
        var serverArgs = ["mcp"]
        if let socket { serverArgs += ["--socket", socket] }
        let server = ([quoted(shim)] + serverArgs).joined(separator: " ")
        let jsonArgs = serverArgs.map { "\"\($0)\"" }.joined(separator: ",")
        let config = #"{"mcpServers":{"gizmate":{"command":"\#(shim)","args":[\#(jsonArgs)]}}}"#
        let socketNote = socket ?? "~/Library/Application Support/Gizmate/mcp.sock"
        return """
        Gizmate is a macOS app running on this Mac. It makes "gizmos": small tools that \
        live on a ring under the cursor or on a screen edge, built from a conversation. \
        It is an MCP server; you build gizmos by calling its tools. Set it up:

        1. Register the server under the name "gizmate" with the agent you are running as:
           Claude Code:    claude mcp add --scope user gizmate -- \(server)
           Codex:          codex mcp add gizmate -- \(server)
           Other clients:  add this to the client's MCP configuration:
                           \(config)
        2. Reload so the server connects (Claude Code: /mcp), then call its \
        capabilities_list tool. The server's instructions describe the workflow: \
        capabilities_list and components_list first, gizmos_stage, gizmos_run with the \
        draftID, gizmos_activate, then workspace_apply to place the gizmo on the ring or \
        an edge.
        3. Tell the user Gizmate is connected and ask what they want to make.

        Gizmate must be running for the server to answer; its socket is \(socketNote). \
        A first run may install a Python runtime and take a minute; raise your MCP tool \
        timeout if a call is cut off.

        """
    }

    private static func quoted(_ path: String) -> String {
        "\"\(path)\""
    }
}
