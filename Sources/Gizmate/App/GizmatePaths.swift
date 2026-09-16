import Foundation

/// Every byte Gizmate writes outside UserDefaults lives under one directory, so a
/// full reset is a single `rm -rf` (see the `reset-new-user` flow) and nothing
/// Gizmate installs ever touches the user's own tooling.
///
/// `~/Library/Application Support/Gizmate/`
///   `Tools/<uuid>/tool.json` + `main.py`  — one folder per tool
///   `bin/`                               — the pinned `uv` binary
///   `python/`                            — uv's managed interpreters
///   `cache/`                             — uv's package cache
enum GizmatePaths {
    /// The app's support directory, created on first access. The one place it is
    /// named: `KeychainStore.storageDirectory` reads back through here so API
    /// keys cannot end up in a different folder than the gizmos.
    static let root: URL = {
        let appSupport = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!
        if let configured = developmentSetting(environmentKey: "GIZMATE_DATA_ROOT", infoKey: "GizmateDevelopmentDataRoot") {
            do {
                let dir = try developmentRoot(configured)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                return dir
            } catch {
                // An invalid isolated launch must never fall through to the
                // real user's data directory and mutate it during a test.
                fatalError("GIZMATE_DATA_ROOT must be an absolute, writable directory other than the filesystem root.")
            }
        }
        let dir = appSupport.appending(path: "Gizmate", directoryHint: .isDirectory)
        if !FileManager.default.fileExists(atPath: dir.path) {
            seed(dir, from: appSupport.appending(path: "Nugumi", directoryHint: .isDirectory))
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Explicit developer isolation, also used by packaged acceptance runs.
    /// Does not expand variables, seed legacy data or change user defaults.
    static func developmentRoot(_ path: String) throws -> URL {
        guard path.hasPrefix("/"), !path.contains("\0") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        var components: [Substring] = []
        for component in path.split(separator: "/") {
            if component == ".." { if !components.isEmpty { components.removeLast() } }
            else if component != "." { components.append(component) }
        }
        guard !components.isEmpty else { throw CocoaError(.fileWriteInvalidFileName) }
        let url = URL(fileURLWithPath: "/" + components.joined(separator: "/"), isDirectory: true).standardizedFileURL
        guard url.path != "/" else { throw CocoaError(.fileWriteInvalidFileName) }
        return url
    }

    /// Preview bundles keep their isolation when Finder launches them without
    /// an environment. Production builds only honor the explicit environment.
    static func developmentSetting(
        environmentKey: String,
        infoKey: String,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        infoDictionary: [String: Any] = Bundle.main.infoDictionary ?? [:]
    ) -> String? {
        if let value = environment[environmentKey] { return value }
        #if DEBUG
        guard let value = infoDictionary[infoKey] else { return nil }
        guard let path = value as? String else {
            fatalError("Development directory settings must be absolute path strings.")
        }
        return path
        #else
        return nil
        #endif
    }

    static var isIsolated: Bool {
        developmentSetting(environmentKey: "GIZMATE_DATA_ROOT", infoKey: "GizmateDevelopmentDataRoot") != nil
    }

    /// Regenerable on demand, and large: uv's pinned binary, its managed
    /// interpreters, its package cache, and two run-scratch directories. Together
    /// they are most of the folder's bytes and none of its value.
    static let regenerable: Set<String> = [
        "bin", "python", "cache", "ToolWorkerGate",
        // Left behind by the Node sidecar and its chat, both removed on
        // 2026-09-16. An older install still has them; nothing reads them.
        "ToolAgentRuns", "AgentCore",
    ]

    /// Gizmate installs *beside* an existing Nugumi rather than over it, which
    /// means a different bundle ID and therefore its own support directory. A
    /// beta user should not have to re-enter API keys or rebuild gizmos to get
    /// that, so the first launch copies across what is not regenerable. A copy,
    /// not a move: the Nugumi still on their Mac has to keep working.
    static func seed(_ dir: URL, from legacy: URL) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: legacy, includingPropertiesForKeys: nil
        ) else { return }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for entry in entries where !regenerable.contains(entry.lastPathComponent) {
            try? fm.copyItem(at: entry, to: dir.appending(path: entry.lastPathComponent))
        }
    }

    static var tools: URL { ensure(root.appending(path: "Tools", directoryHint: .isDirectory)) }
    static var bin: URL { ensure(root.appending(path: "bin", directoryHint: .isDirectory)) }
    static var pythonInstall: URL { ensure(root.appending(path: "python", directoryHint: .isDirectory)) }
    static var cache: URL { ensure(root.appending(path: "cache", directoryHint: .isDirectory)) }
    /// Pictures attached to notes, one JPEG (plus its thumbnail) per attachment.
    /// Files rather than bytes in the notes plist: that plist is rewritten whole
    /// on every keystroke.
    static var noteImages: URL {
        ensure(root.appending(path: "note-images", directoryHint: .isDirectory))
    }

    /// The MCP server's Unix socket. A file, not a directory, so no `ensure`;
    /// the server creates it on bind and unlinks it on stop. Under `root` so
    /// the `gizmo` shim can find it with the same two rules (`GIZMATE_DATA_ROOT`,
    /// else Application Support) and no bundle probing.
    static var mcpSocket: URL { root.appending(path: "mcp.sock") }

    /// A fresh scratch directory for one tool run. The caller owns cleanup.
    static func makeRunDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "gizmate-tool-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func ensure(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
