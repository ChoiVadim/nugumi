import Foundation

/// The one line Home shows. It has to be short enough to paste into a chat
/// without reading it, and it must not name this Mac: `~/.local/bin/gizmo`
/// is the same on every machine, so the app keeps that link pointing at its
/// own shim (`MCPShimLink`). `gizmo setup` then prints everything the agent
/// needs, with real paths — the line stays short and the instructions can grow.
enum AgentConnectCommand {
    static func line(command: String, socket: URL?) -> String {
        var words = ["Run", command, "setup"]
        if let socket { words += ["--socket", socket.path] }
        return words.joined(separator: " ")
    }
}

/// `~/.local/bin/gizmo`, kept pointing at the running app's shim.
///
/// A symlink, so the bundle stays the one copy of the binary and a moved or
/// rebuilt app is fixed on its next launch. `~/.local/bin` because it is
/// user-writable without a prompt and the place the harnesses' own native
/// installers use; the line names the path in full, so PATH need not include it.
enum MCPShimLink {
    static let displayPath = "~/.local/bin/gizmo"

    static func url(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".local/bin/gizmo")
    }

    /// True when the link exists and points at exactly this shim.
    static func isInstalled(for shim: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url(home: home).path)) == shim.path
    }

    /// Creates or repoints the link. A regular file at that path (a copy
    /// somebody put there by hand) is left alone and reported.
    static func install(shim: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        let fileManager = FileManager.default
        let link = url(home: home)
        try fileManager.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let existing = try? fileManager.destinationOfSymbolicLink(atPath: link.path) {
            if existing == shim.path { return }
            try fileManager.removeItem(at: link)
        } else if fileManager.fileExists(atPath: link.path) {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: link.path])
        }
        try fileManager.createSymbolicLink(at: link, withDestinationURL: shim)
    }
}
