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
            guard let options = Options.parse(Array(arguments.dropFirst())) else { usage(); exit(2) }
            let socket = options.socket ?? GizmoCLIPaths.defaultSocketPath(
                environment: ProcessInfo.processInfo.environment,
                home: NSHomeDirectory()
            )
            exit(StdioBridge.run(socketPath: socket))
        case "setup":
            guard let options = Options.parse(Array(arguments.dropFirst())) else { usage(); exit(2) }
            FileHandle.standardOutput.write(Data(SetupText.render(shim: executablePath, socket: options.socket).utf8))
            exit(0)
        case "help", "--help", "-h":
            usage()
            exit(0)
        default:
            usage()
            exit(2)
        }
    }

    struct Options {
        /// `--socket PATH`, for an app running on an isolated data root the
        /// shim could not otherwise know about. nil means the default.
        var socket: String?

        /// nil on a usage error.
        static func parse(_ options: [String]) -> Options? {
            var parsed = Options()
            var index = 0
            while index < options.count {
                guard options[index] == "--socket", index + 1 < options.count else { return nil }
                parsed.socket = options[index + 1]
                index += 2
            }
            return parsed
        }
    }

    /// Absolute and with the `~/.local/bin/gizmo` link resolved, so the
    /// registrations `setup` prints name the binary itself: a harness spawns
    /// it directly, from any directory, and a relinked app changes nothing
    /// already registered.
    static var executablePath: String {
        (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
            .resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// stdout is the protocol channel and carries nothing else, ever.
    static func usage() {
        FileHandle.standardError.write(Data("""
        usage: gizmo setup [--socket PATH]
               gizmo mcp   [--socket PATH]

        setup  prints what an agent needs to register Gizmate as an MCP server.
        mcp    connects a Model Context Protocol client on stdin/stdout to the
               running Gizmate app (this is the command the registration runs).

        """.utf8))
    }
}
