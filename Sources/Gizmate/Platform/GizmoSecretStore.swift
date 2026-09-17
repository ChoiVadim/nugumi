import Foundation
import GizmateToolAgentCore

/// The values a gizmo's python operations are handed, and that nothing else
/// reads back.
///
/// Per gizmo, not per name. Two gizmos that each want a `NOTION_TOKEN` hold
/// their own, so installing one never hands it the key another was given, and
/// deleting one takes its keys with it. A secret survives an edit of the
/// gizmo's script, unlike its permission, which is keyed by the package's
/// exact bytes on purpose (`GizmoPackagePermission`): the person gave the key
/// to the gizmo, not to a revision of it.
///
/// What this buys, and what it does not. It keeps a value off the protocol
/// surface: out of the manifest `gizmos_inspect` returns, out of the state
/// `state_read` serves every connected agent, out of run records, artifacts
/// and replies. It does not hide the value from a connected agent, which runs
/// as this user and can read `~/Library` — the same stance every other file
/// here takes. The point is that a token stops being something an agent trips
/// over and echoes into a transcript.
struct GizmoSecretStore: Sendable {
    /// `<platform root>/Secrets`, beside Packages and Permissions. Not the
    /// legacy `<support root>/Secrets`, which is keyed by name alone and
    /// feeds V1 tools through `ToolSecrets`.
    let root: URL

    init(root: URL) {
        self.root = root.appendingPathComponent("Secrets", isDirectory: true)
    }

    /// Uppercase, digits, underscore, not opening with either a digit or an
    /// underscore. The same rule `ToolSecrets` has always used, and for the
    /// same two reasons: it is exactly what these become in the child
    /// process, and a name that cannot hold `/`, `.` or a null byte cannot
    /// walk out of its directory. Names arrive from a model-written manifest,
    /// so it is checked on every read rather than at entry alone.
    static func isValidName(_ name: String) -> Bool { ToolSecrets.isValidName(name) }

    /// A gizmo id is model-written too and may be any string, so it never
    /// becomes a path component: the directory is its digest, the way a
    /// package's permission file is.
    private func directory(for gizmoID: String) -> URL {
        root.appendingPathComponent(GizmoDisk.key(gizmoID), isDirectory: true)
    }

    private func file(_ name: String, for gizmoID: String) -> URL? {
        guard Self.isValidName(name) else { return nil }
        return directory(for: gizmoID).appendingPathComponent(name)
    }

    func value(_ name: String, for gizmoID: String) -> String? {
        guard let file = file(name, for: gizmoID),
              let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func isSet(_ name: String, for gizmoID: String) -> Bool { value(name, for: gizmoID) != nil }

    /// Written 0600 like every other credential here, and refused rather than
    /// stored empty: a name with no value is what "not set" means, so an
    /// empty write is a clear, and the caller says which it meant.
    func set(_ value: String, named name: String, for gizmoID: String) throws {
        guard let file = file(name, for: gizmoID) else {
            throw GizmoPlatformError.execution("\"\(name)\" is not a name a secret can have: uppercase letters, digits and underscore, 1 to 64 of them, not opening with a digit or an underscore, because it becomes an environment variable.")
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw GizmoPlatformError.execution("A secret's value is empty, which is what clearing one means. Pass value null to clear \(name), or a value to set it.")
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(trimmed.utf8).write(to: file, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    func clear(_ name: String, for gizmoID: String) {
        guard let file = file(name, for: gizmoID) else { return }
        try? FileManager.default.removeItem(at: file)
    }

    /// Every secret a deleted gizmo held. Called where its revisions and its
    /// approval file go, since a key nobody can reach is a key nobody meant
    /// to keep.
    func removeAll(for gizmoID: String) {
        try? FileManager.default.removeItem(at: directory(for: gizmoID))
    }

    /// The declared names a run would be handed, in the manifest's order,
    /// each with whether it has a value. What `gizmos_inspect` reports and
    /// what a refusal counts.
    func declared(_ manifest: GizmoManifestV2) -> [(name: String, isSet: Bool)] {
        manifest.secrets.map { ($0, isSet($0, for: manifest.id)) }
    }

    /// The declared names with no value. A run stops on these before the
    /// script starts: a script handed a missing key fails somewhere inside a
    /// third party's error message, and the person reads that instead of
    /// "you have not given it the key yet".
    func missing(_ manifest: GizmoManifestV2) -> [String] {
        declared(manifest).filter { !$0.isSet }.map(\.name)
    }

    func environment(_ manifest: GizmoManifestV2) -> [String: String] {
        var environment: [String: String] = [:]
        for name in manifest.secrets {
            if let value = value(name, for: manifest.id) { environment[name] = value }
        }
        return environment
    }
}
