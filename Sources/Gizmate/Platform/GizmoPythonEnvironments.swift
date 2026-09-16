import CryptoKit
import Foundation
import GizmateToolAgentCore

/// One uv environment per PEP 723 header, under `<platform root>/Environments/<key>`.
///
/// uv keys a script's environment on the script's path, and every run copies
/// its package into a workspace of its own, so every python run made an
/// environment and nothing removed one: 4,130 under `cache/environments-v2`,
/// and a resident ticking every 10 seconds added about 340 an hour (tester1
/// round 11 N2). Gizmate now picks the environment itself, through
/// `VIRTUAL_ENV` and uv's `--active`, keyed by what decides its contents: the
/// `# /// script` block and the uv the app pins. Every run of every revision
/// with that header shares one, and what no live gizmo, draft or run in
/// flight can ask for is removed at launch and after a delete.
enum GizmoPythonEnvironments {
    /// The `# /// script` block as written, from its opening line through
    /// `# ///`, or through the end of the file when it never closes: uv is
    /// the one to refuse that, with its own message. nil without one.
    static func header(of script: String) -> String? {
        var lines: [String] = []
        // Not `split(separator: "\n")`: Swift reads "\r\n" as one character,
        // so that never splits a script written on Windows.
        for line in script.components(separatedBy: "\n") {
            let marker = line.trimmingCharacters(in: .newlines)
            if lines.isEmpty {
                guard marker == "# /// script" else { continue }
            }
            lines.append(line)
            if marker == "# ///" { break }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// The directory name of a script's environment: sixteen hex digits of
    /// the header and the uv version, so a bumped uv starts afresh and the
    /// old set is pruned. Scripts without a header share one.
    static func key(script: String, uvVersion: String = UVBootstrap.pinnedVersion) -> String {
        let digest = SHA256.hash(data: Data(("uv \(uvVersion)\n" + (header(of: script) ?? "")).utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Removes every entry under `root` whose name is not in `keep`, and says
    /// how many went. A missing root holds nothing.
    @discardableResult
    static func prune(_ root: URL, keeping keep: Set<String>) -> Int {
        let entries = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        var removed = 0
        for entry in entries where !keep.contains(entry.lastPathComponent) {
            if (try? FileManager.default.removeItem(at: entry)) != nil { removed += 1 }
        }
        return removed
    }
}

extension GizmoPlatform {
    var pythonEnvironments: URL { root.appendingPathComponent("Environments", isDirectory: true) }

    /// The keys a live gizmo's active or retained revisions, a draft, or a
    /// run in flight can ask for. A deleted gizmo's retained revisions keep
    /// its bytes for gizmos_restore, not its environment: a restored gizmo's
    /// first run builds it again.
    func referencedPythonEnvironments() -> Set<String> {
        var snapshots: [GizmoPackageSnapshot] = []
        for package in packages.packages {
            for revision in packages.retainedRevisions(for: package.manifest.id) {
                if let snapshot = try? packages.package(package.manifest.id, revision: revision) { snapshots.append(snapshot) }
            }
        }
        snapshots += packages.drafts.map { GizmoPackageSnapshot(manifest: $0.manifest, directory: $0.directory) }
        for id in activeRunIDs {
            guard let run = runs.runs.first(where: { $0.id == id }),
                  let snapshot = try? packages.package(run.gizmoID, revision: run.gizmoRevision) else { continue }
            snapshots.append(snapshot)
        }
        var keys: Set<String> = []
        for snapshot in snapshots {
            for operation in snapshot.manifest.operations where operation.execution.runtime == .python {
                guard let entry = operation.execution.entry,
                      let file = try? GizmoDisk.packageFile(entry, under: snapshot.directory),
                      let script = try? String(contentsOf: file, encoding: .utf8) else { continue }
                keys.insert(GizmoPythonEnvironments.key(script: script))
            }
        }
        return keys
    }

    /// Removes the environments nothing references; how many went.
    @discardableResult
    func prunePythonEnvironments() -> Int {
        GizmoPythonEnvironments.prune(pythonEnvironments, keeping: referencedPythonEnvironments())
    }
}
