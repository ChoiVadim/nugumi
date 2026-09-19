import Foundation
import GizmateToolAgentCore

/// Approval follows exact package bytes, including staged files. A revision
/// label alone is not immutable until installation finishes.
@MainActor
enum GizmoPackagePermission {
    static func file(_ package: GizmoPackageSnapshot, root: URL) throws -> URL {
        // The manifest as stored, not re-encoded: the day the model gained
        // `secrets` (2026-09-17), every manifest re-encoded with one more key,
        // every approval before it was orphaned, and the Clipboard, whose
        // runs may not ask, failed every copy from then on. Stored bytes are
        // what the older build encoded, so its approvals keep their key.
        let stored = try? Data(contentsOf: package.directory.appendingPathComponent("manifest.json"))
        let encoded = try stored ?? GizmoDisk.encode(package.manifest)
        let hasLegacy = package.manifest.operations.allSatisfy { $0.execution.runtime == .native && $0.execution.capability == "legacy.execute" && $0.execution.entry == nil }
        let files = hasLegacy ? "" : try GizmoPackageStore.fingerprint(package.directory)
        let key = GizmoDisk.key(String(decoding: encoded, as: UTF8.self) + "\n" + files)
        return root.appendingPathComponent("Permissions/" + key + ".json")
    }

    /// Records `capabilities` as approved for these exact bytes, keeping any
    /// approval already on file. The card writes here after Allow; a harness
    /// call writes here instead of showing one.
    static func approve(_ capabilities: Set<String>, for package: GizmoPackageSnapshot, root: URL) throws {
        let file = try file(package, root: root)
        let approved = (try? GizmoDisk.read(Set<String>.self, from: file)) ?? []
        try GizmoDisk.write(approved.union(capabilities), to: file)
    }
}
