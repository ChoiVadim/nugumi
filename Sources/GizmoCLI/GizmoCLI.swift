import Foundation

/// `gizmo mcp [--socket PATH]`: the stdio face of Gizmate's MCP server.
///
/// Every harness speaks MCP over a child process's stdin and stdout; the app
/// is already running and listens on a Unix socket instead. This pumps one
/// into the other and nothing else. It links Foundation only, so a harness
/// session costs one tiny process rather than a second copy of the app.
@main
struct GizmoCLI {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        switch arguments.first {
        case "mcp":
            guard let socket = socketPath(from: Array(arguments.dropFirst())) else { usage(); exit(2) }
            exit(StdioBridge.run(socketPath: socket))
        case "help", "--help", "-h":
            usage()
            exit(0)
        default:
            usage()
            exit(2)
        }
    }

    /// The default mirrors `GizmatePaths` without linking it (its initializer
    /// seeds and creates directories): `GIZMATE_DATA_ROOT`, else Application
    /// Support. `--socket` is for an app running on an isolated root.
    static func socketPath(from options: [String]) -> String? {
        var socket = GizmoCLIPaths.defaultSocketPath(
            environment: ProcessInfo.processInfo.environment,
            home: NSHomeDirectory()
        )
        var index = 0
        while index < options.count {
            guard options[index] == "--socket", index + 1 < options.count else { return nil }
            socket = options[index + 1]
            index += 2
        }
        return socket
    }

    /// stdout is the protocol channel and carries nothing else, ever.
    static func usage() {
        FileHandle.standardError.write(Data("""
        usage: gizmo mcp [--socket PATH]

        Connects a Model Context Protocol client on stdin/stdout to the running
        Gizmate app. Register it with your agent, for example:

          claude mcp add --scope user gizmate -- \(CommandLine.arguments[0]) mcp
          codex mcp add gizmate -- \(CommandLine.arguments[0]) mcp

        """.utf8))
    }
}
