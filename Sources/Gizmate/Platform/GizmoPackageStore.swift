import Combine
import Foundation
import GizmateToolAgentCore

/// An installed gizmo this Gizmate can no longer run: its manifest names a
/// runtime, or its legacy definition a tool kind, that was removed. Kept as
/// a record with the reason rather than skipped (tester1 F39, N4, N5): its
/// ring slot and edge tab are the user's, the list and inspect say why, and
/// delete is the one call that acts on it.
struct GizmoUnavailablePackage: Equatable, Sendable {
    let id: String
    let name: String
    let revision: String
    let reason: String
}

struct GizmoPackageSnapshot: Sendable {
    let manifest: GizmoManifestV2
    let directory: URL

    func file(_ path: String) throws -> URL { try GizmoDisk.packageFile(path, under: directory) }
}

struct GizmoStagedPackage: Identifiable {
    let id: String
    let manifest: GizmoManifestV2
    let directory: URL
    let fingerprint: String
    var previewRunID: String? = nil
    var previewSucceeded: Bool = false
}

/// Publishes a new active pointer only after the complete immutable revision
/// exists. A failed write never changes the previously runnable package.
@MainActor
final class GizmoPackageStore: ObservableObject {
    @Published private(set) var packages: [GizmoPackageSnapshot] = []
    @Published private(set) var drafts: [GizmoStagedPackage] = []
    /// Active pointers whose gizmo cannot run in this Gizmate; see the type.
    @Published private(set) var unavailable: [GizmoUnavailablePackage] = []
    @Published private(set) var loadErrors: [String] = []
    /// Drafts consumed by activation this launch, so a repeated activate can
    /// say what the draft became instead of "unavailable" (tester1 F22).
    private(set) var consumedDrafts: [String: (gizmoID: String, revision: String)] = [:]
    /// Told the id after every delete, whichever caller made it: the platform
    /// prunes the python environments nothing references any more.
    var didDelete: (String) -> Void = { _ in }
    /// Told the id after a purge: the platform drops what only that gizmo
    /// referenced (its state, its runs, the artifacts nothing else took).
    var didPurge: (String) -> Void = { _ in }
    /// Deletion keeps revisions so a person can undo; it was never an
    /// archive. One day of testing left 160 deleted gizmos, 104 KB of
    /// gizmos_list with includeDeleted, so a tombstone expires a week after
    /// the delete and the launch sweep purges it.
    static let tombstoneLifetime: TimeInterval = 7 * 24 * 60 * 60
    let root: URL

    private struct Active: Codable { let id: String; let revision: String; let fingerprint: String }
    private struct Deleted: Codable { let deletedAt: String }
    private struct Revision: Codable { let fingerprint: String }
    private struct Draft: Codable { let id: String; let fingerprint: String; var previewRunID: String? = nil; var previewSucceeded: Bool? = nil }
    private var packagesRoot: URL { root.appendingPathComponent("Packages", isDirectory: true) }
    private var draftsRoot: URL { root.appendingPathComponent("Drafts", isDirectory: true) }
    private var seedRecord: URL { root.appendingPathComponent("seeded.json") }

    init(root: URL) {
        self.root = root
        reload()
    }

    func package(_ id: String, revision: String? = nil) throws -> GizmoPackageSnapshot {
        if let revision {
            let directory = revisionDirectory(id: id, revision: revision)
            let manifest = try GizmoDisk.read(GizmoManifestV2.self, from: directory.appendingPathComponent("manifest.json"))
            try manifest.validate()
            guard manifest.id == id, manifest.revision == revision else { throw GizmoPlatformError.immutableRevision }
            let metadata = try GizmoDisk.read(Revision.self, from: directory.appendingPathComponent(".revision.json"))
            guard try Self.fingerprint(directory) == metadata.fingerprint else { throw GizmoPlatformError.immutableRevision }
            return GizmoPackageSnapshot(manifest: manifest, directory: directory)
        }
        guard let package = packages.first(where: { $0.manifest.id == id }) else { throw GizmoPlatformError.missingPackage(id) }
        return try self.package(id, revision: package.manifest.revision)
    }

    @discardableResult
    func stage(_ manifest: GizmoManifestV2, files: [String: Data]) throws -> GizmoStagedPackage {
        try manifest.validate()
        guard files.count <= 128, files.values.reduce(0, { $0 + $1.count }) <= 16 * 1024 * 1024 else {
            throw GizmoPlatformError.execution("The package exceeds the file limit.")
        }
        for operation in manifest.operations {
            if let entry = operation.execution.entry, files[entry] == nil {
                let names = files.isEmpty ? "files is empty" : "files: " + files.keys.sorted().joined(separator: ", ")
                throw GizmoPlatformError.execution("operation \"\(operation.id)\": entry \"\(entry)\" is not in files (\(names)). Call gizmos_stage again with it.")
            }
        }
        let id = UUID().uuidString
        let directory = try GizmoDisk.ensure(draftsRoot.appendingPathComponent(id, isDirectory: true))
        do {
            for (path, data) in files {
                guard !["manifest.json", ".revision.json", ".draft.json"].contains(path) else { throw GizmoPlatformError.invalidPackagePath(path) }
                let destination = try GizmoDisk.packageFile(path, under: directory)
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: destination, options: .atomic)
            }
            for operation in manifest.operations {
                if let entry = operation.execution.entry {
                    let file = try GizmoDisk.packageFile(entry, under: directory)
                    _ = try GizmoDisk.regularFile(file, within: [directory], maximumBytes: 4 * 1024 * 1024)
                }
            }
            try GizmoDisk.write(manifest, to: directory.appendingPathComponent("manifest.json"))
            let fingerprint = try Self.fingerprint(directory)
            try GizmoDisk.write(Draft(id: id, fingerprint: fingerprint), to: directory.appendingPathComponent(".draft.json"))
            let draft = GizmoStagedPackage(id: id, manifest: manifest, directory: directory, fingerprint: fingerprint)
            drafts.append(draft)
            return draft
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    @discardableResult
    func save(_ draftID: String, requiringPreview: Bool = false) throws -> GizmoPackageSnapshot {
        guard let draft = drafts.first(where: { $0.id == draftID }) else { throw GizmoPlatformError.missingPackage(draftID) }
        guard try Self.fingerprint(draft.directory) == draft.fingerprint else { throw GizmoPlatformError.immutableRevision }
        guard !requiringPreview || draft.previewSucceeded else { throw GizmoPlatformError.execution("Run a successful preview before saving this revision.") }
        let manifest = draft.manifest
        let target = revisionDirectory(id: manifest.id, revision: manifest.revision)
        if FileManager.default.fileExists(atPath: target.path) {
            let revision = try GizmoDisk.read(Revision.self, from: target.appendingPathComponent(".revision.json"))
            guard revision.fingerprint == draft.fingerprint,
                  try Self.fingerprint(target) == draft.fingerprint else { throw GizmoPlatformError.immutableRevision }
        } else {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let pending = target.deletingLastPathComponent().appendingPathComponent(".pending-\(UUID().uuidString)")
            do {
                try FileManager.default.copyItem(at: draft.directory, to: pending)
                try FileManager.default.removeItem(at: pending.appendingPathComponent(".draft.json"))
                try GizmoDisk.write(Revision(fingerprint: draft.fingerprint), to: pending.appendingPathComponent(".revision.json"))
                try FileManager.default.moveItem(at: pending, to: target)
            } catch {
                try? FileManager.default.removeItem(at: pending)
                throw error
            }
        }
        try writeActive(Active(id: manifest.id, revision: manifest.revision, fingerprint: draft.fingerprint))
        discardDraft(draftID)
        consumedDrafts[draftID] = (manifest.id, manifest.revision)
        reload()
        return try package(manifest.id)
    }

    /// What Gizmate last seeded under each bundled id, by revision: the one
    /// value that tells a package the person still has as it shipped from one
    /// they, or an agent, replaced. An id here that is not installed was
    /// deleted, and a deleted gizmo never comes back by itself.
    ///
    /// The record was a plain list of ids until 2026-09-17, when a fix to a
    /// shipped gizmo (the clipboard history, which recorded a copied file as
    /// its name) could reach no install that already had it. A list is read
    /// as "seeded at whatever is installed now", so the next build's fix
    /// lands; the one cost is a bundled gizmo replaced before that day, which
    /// takes the shipped one back with its own revision still retained and
    /// `gizmos_restore` with that revision bringing it back.
    func seededRevisions() -> [String: String] {
        if let record = try? GizmoDisk.read([String: String].self, from: seedRecord) { return record }
        let legacy = (try? GizmoDisk.read(Set<String>.self, from: seedRecord)) ?? []
        return Dictionary(uniqueKeysWithValues: legacy.map { ($0, activeRevision(for: $0) ?? "") })
    }

    /// A bundled package is ordinary editable content once installed: deleted
    /// or changed packages are never silently restored by a later launch. One
    /// the person still has exactly as Gizmate seeded it is a different thing
    /// — nothing of theirs is in it — so a build that ships a newer revision
    /// of it seeds that revision over the old one, the way every other part of
    /// the app updates.
    @discardableResult
    func seed(_ manifest: GizmoManifestV2, files: [String: Data]) throws -> Bool {
        var seeded = seededRevisions()
        if let installed = activeRevision(for: manifest.id) {
            guard seeded[manifest.id] == installed, installed != manifest.revision else { return false }
        } else {
            guard seeded[manifest.id] == nil else { return false }
        }
        let draft = try stage(manifest, files: files)
        _ = try save(draft.id)
        seeded[manifest.id] = manifest.revision
        try GizmoDisk.write(seeded, to: seedRecord)
        return true
    }

    func delete(_ id: String) throws {
        // Keep revisions because existing run/artifact references still name
        // them. Removing the active pointer is a recoverable catalog removal.
        let directory = packageDirectory(id)
        let pointer = directory.appendingPathComponent("active.json")
        if FileManager.default.fileExists(atPath: pointer.path) { try FileManager.default.removeItem(at: pointer) }
        if FileManager.default.fileExists(atPath: directory.path) {
            try GizmoDisk.write(Deleted(deletedAt: ISO8601DateFormatter().string(from: Date())), to: directory.appendingPathComponent("deleted.json"))
        }
        var seeded = seededRevisions()
        seeded[id] = activeRevision(for: id) ?? seeded[id] ?? ""
        try GizmoDisk.write(seeded, to: seedRecord)
        reload()
        didDelete(id)
    }

    /// When a deleted gizmo was deleted; nil for one that is installed or
    /// unknown. A tombstone from before the record was written (every one
    /// of 2026-09-17's) dates from its directory: removing active.json was
    /// the last thing that touched it.
    func deletedAt(for id: String) -> Date? {
        let directory = packageDirectory(id)
        guard !FileManager.default.fileExists(atPath: directory.appendingPathComponent("active.json").path),
              !retainedRevisions(for: id).isEmpty else { return nil }
        if let record = try? GizmoDisk.read(Deleted.self, from: directory.appendingPathComponent("deleted.json")),
           let date = ISO8601DateFormatter().date(from: record.deletedAt) { return date }
        return try? directory.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// When a deleted gizmo's retained revisions go; nil for an installed one.
    func expiry(for id: String) -> Date? {
        deletedAt(for: id).map { $0.addingTimeInterval(Self.tombstoneLifetime) }
    }

    /// Removes everything kept under the id of a gizmo that is not
    /// installed: a deleted one's retained revisions and its record, every
    /// draft staged for it and never activated (tester1 round 13 N2: nothing
    /// removed a draft's previews), and the approvals of all those exact
    /// bytes, which nothing else can share: the approval key holds the
    /// manifest's id. Refuses an installed gizmo; a delete comes first.
    func purge(_ id: String) throws {
        let directory = packageDirectory(id)
        if let installed = activeRevision(for: id) ?? unavailable.first(where: { $0.id == id })?.revision {
            throw GizmoPlatformError.execution("\(id) is installed at revision \"\(installed)\"; only a deleted gizmo can be purged. Call gizmos_delete with purge true.")
        }
        let staged = stagedDrafts(for: id)
        let hasRevisions = FileManager.default.fileExists(atPath: directory.path)
        guard hasRevisions || !staged.isEmpty else { throw GizmoPlatformError.missingPackage(id) }
        let snapshots = retainedRevisions(for: id).compactMap { try? package(id, revision: $0) }
            + staged.map { GizmoPackageSnapshot(manifest: $0.manifest, directory: $0.directory) }
        for snapshot in snapshots {
            guard let approval = try? GizmoPackagePermission.file(snapshot, root: root) else { continue }
            try? FileManager.default.removeItem(at: approval)
        }
        if hasRevisions { try FileManager.default.removeItem(at: directory) }
        for draft in staged { discardDraft(draft.id) }
        didPurge(id)
    }

    /// Drafts staged for this gizmo id and not yet activated.
    func stagedDrafts(for id: String) -> [GizmoStagedPackage] {
        drafts.filter { $0.manifest.id == id }
    }

    /// Purges every tombstone past its expiry, drafts staged for it included,
    /// and says which.
    @discardableResult
    func purgeExpired(now: Date = Date()) -> [String] {
        deletedIDs().filter { id in
            guard let expiry = expiry(for: id), expiry <= now else { return false }
            return (try? purge(id)) != nil
        }
    }

    /// Gizmos with retained revisions and no active pointer: deleted, and
    /// restorable by id. Read from disk, since nothing else lists them.
    func deletedIDs() -> [String] {
        let directories = (try? FileManager.default.contentsOfDirectory(at: packagesRoot, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        return directories.compactMap { directory -> String? in
            guard !FileManager.default.fileExists(atPath: directory.appendingPathComponent("active.json").path) else { return nil }
            let revisions = (try? FileManager.default.contentsOfDirectory(at: directory.appendingPathComponent("revisions"), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            return revisions.lazy.compactMap { try? GizmoDisk.read(GizmoManifestV2.self, from: $0.appendingPathComponent("manifest.json")).id }.first
        }.sorted()
    }

    func activeRevision(for id: String) -> String? {
        packages.first(where: { $0.manifest.id == id })?.manifest.revision
    }

    func retainedRevisions(for id: String) -> [String] {
        let root = packageDirectory(id).appendingPathComponent("revisions", isDirectory: true)
        let directories = (try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: .skipsHiddenFiles
        )) ?? []
        return directories.compactMap { directory in
            try? GizmoDisk.read(GizmoManifestV2.self, from: directory.appendingPathComponent("manifest.json")).revision
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Restores an active pointer to an already verified immutable revision.
    /// No package bytes are copied or rewritten.
    @discardableResult
    func activateRetained(id: String, revision: String) throws -> GizmoPackageSnapshot {
        let snapshot = try package(id, revision: revision)
        let metadata = try GizmoDisk.read(Revision.self, from: snapshot.directory.appendingPathComponent(".revision.json"))
        guard try Self.fingerprint(snapshot.directory) == metadata.fingerprint else {
            throw GizmoPlatformError.immutableRevision
        }
        try writeActive(Active(id: id, revision: revision, fingerprint: metadata.fingerprint))
        reload()
        return try package(id)
    }

    /// The one way an active pointer is written: a gizmo with one is no
    /// tombstone, so the delete record goes with it.
    private func writeActive(_ active: Active) throws {
        let directory = packageDirectory(active.id)
        try GizmoDisk.write(active, to: directory.appendingPathComponent("active.json"))
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("deleted.json"))
    }

    /// Why a draft is not in `drafts`: consumed by activation, or never staged.
    func draftError(_ draftID: String) -> GizmoPlatformError {
        if let consumed = consumedDrafts[draftID] {
            return .draftConsumed(draftID, gizmoID: consumed.gizmoID, revision: consumed.revision)
        }
        return .missingDraft(draftID)
    }

    func discardDraft(_ id: String) {
        guard let draft = drafts.first(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: draft.directory)
        drafts.removeAll { $0.id == id }
    }

    func recordPreview(_ draftID: String, runID: String, succeeded: Bool) throws {
        guard let index = drafts.firstIndex(where: { $0.id == draftID }) else { throw GizmoPlatformError.missingPackage(draftID) }
        let draft = drafts[index]
        guard try Self.fingerprint(draft.directory) == draft.fingerprint else { throw GizmoPlatformError.immutableRevision }
        try GizmoDisk.write(Draft(id: draft.id, fingerprint: draft.fingerprint, previewRunID: runID, previewSucceeded: succeeded),
                            to: draft.directory.appendingPathComponent(".draft.json"))
        drafts[index].previewRunID = runID
        drafts[index].previewSucceeded = succeeded
    }

    func reload() {
        var next: [GizmoPackageSnapshot] = []
        var stranded: [GizmoUnavailablePackage] = []
        var errors: [String] = []
        let directories = (try? FileManager.default.contentsOfDirectory(at: packagesRoot, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        for directory in directories {
            let pointer = directory.appendingPathComponent("active.json")
            guard FileManager.default.fileExists(atPath: pointer.path) else { continue }
            do {
                let active = try GizmoDisk.read(Active.self, from: pointer)
                let snapshot: GizmoPackageSnapshot
                do { snapshot = try package(active.id, revision: active.revision) } catch let error as DecodingError {
                    // A manifest this build cannot read is a gizmo the user
                    // still has, not a file to step over: keep it, with why.
                    stranded.append(strandedRecord(for: active, error: error))
                    continue
                }
                let metadata = try GizmoDisk.read(Revision.self, from: snapshot.directory.appendingPathComponent(".revision.json"))
                guard metadata.fingerprint == active.fingerprint,
                      try Self.fingerprint(snapshot.directory) == active.fingerprint else { throw GizmoPlatformError.immutableRevision }
                if let reason = Self.removedKindReason(snapshot.manifest) {
                    stranded.append(.init(id: active.id, name: snapshot.manifest.name, revision: active.revision, reason: reason))
                } else { next.append(snapshot) }
            } catch { errors.append(error.localizedDescription) }
        }
        packages = next.sorted { $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending }
        unavailable = stranded.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let draftDirectories = (try? FileManager.default.contentsOfDirectory(at: draftsRoot, includingPropertiesForKeys: nil)) ?? []
        drafts = draftDirectories.compactMap { directory in
            do {
                let metadata = try GizmoDisk.read(Draft.self, from: directory.appendingPathComponent(".draft.json"))
                let manifest = try GizmoDisk.read(GizmoManifestV2.self, from: directory.appendingPathComponent("manifest.json"))
                try manifest.validate()
                guard directory.lastPathComponent == metadata.id,
                      try Self.fingerprint(directory) == metadata.fingerprint else { throw GizmoPlatformError.immutableRevision }
                return GizmoStagedPackage(id: metadata.id, manifest: manifest, directory: directory, fingerprint: metadata.fingerprint,
                                          previewRunID: metadata.previewRunID, previewSucceeded: metadata.previewSucceeded ?? false)
            } catch { errors.append(error.localizedDescription); return nil }
        }
        loadErrors = errors
    }

    static let removalDate = "2026-09-16"

    /// Why an active revision that no longer decodes cannot run, read off the
    /// raw JSON: the removed runtime, by name, when that is what broke it;
    /// otherwise the decoder's own diagnosis.
    private func strandedRecord(for active: Active, error: DecodingError) -> GizmoUnavailablePackage {
        let file = revisionDirectory(id: active.id, revision: active.revision).appendingPathComponent("manifest.json")
        let raw = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
        let name = raw["name"] as? String ?? active.id
        let runtimes = ((raw["operations"] as? [[String: Any]]) ?? []).compactMap { ($0["execution"] as? [String: Any])?["runtime"] as? String }
        let known = Set(GizmoRuntimeV2.allCases.map(\.rawValue))
        let reason: String
        if let runtime = runtimes.first(where: { !known.contains($0) }) {
            reason = "\(name) was made with the \"\(runtime)\" runtime, which Gizmate removed on \(Self.removalDate), so it cannot run. Call gizmos_delete with expectedActiveRevision \"\(active.revision)\" to take it off the ring and the edges, or gizmos_stage a new revision with runtime prompt, python or native."
        } else {
            reason = "\(name)'s manifest no longer loads: \(GizmoDecodingDiagnostic.message(error)). Call gizmos_delete with expectedActiveRevision \"\(active.revision)\" to take it off the ring and the edges, or gizmos_stage a new revision."
        }
        return .init(id: active.id, name: name, revision: active.revision, reason: reason)
    }

    /// A migrated legacy tool carries its own JSON inside `legacy.execute`,
    /// kind included; a kind that is no longer a `ToolKind` is the same
    /// removal seen from the other side (tester1 N4), and the lenient decoder
    /// that turned it into a prompt made it fail a minute later with the
    /// wrong message.
    static func removedKindReason(_ manifest: GizmoManifestV2) -> String? {
        let known = Set(ToolKind.allCases.map(\.rawValue))
        for operation in manifest.operations where operation.execution.capability == GizmoComponentCatalog.legacyCapability {
            guard let kind = operation.execution.config["definition"]?["kind"]?.stringValue, !known.contains(kind) else { continue }
            return "\(manifest.name) was made with the \"\(kind)\" tool kind, which Gizmate removed on \(removalDate), so it cannot run. Call gizmos_delete with expectedActiveRevision \"\(manifest.revision)\" to take it off the ring and the edges, or build it again as a prompt, python or native gizmo."
        }
        return nil
    }

    private func packageDirectory(_ id: String) -> URL { packagesRoot.appendingPathComponent(GizmoDisk.key(id), isDirectory: true) }
    private func revisionDirectory(id: String, revision: String) -> URL {
        packageDirectory(id).appendingPathComponent("revisions", isDirectory: true).appendingPathComponent(GizmoDisk.key(revision), isDirectory: true)
    }

    static func fingerprint(_ directory: URL) throws -> String {
        let canonical = directory.resolvingSymlinksInPath().standardizedFileURL
        let prefix = canonical.path.hasSuffix("/") ? canonical.path : canonical.path + "/"
        let enumerator = FileManager.default.enumerator(at: canonical, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        var contents: [String: String] = [:]
        while let url = enumerator?.nextObject() as? URL {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isSymbolicLink != true else { throw GizmoPlatformError.invalidPackagePath(url.lastPathComponent) }
            guard values.isRegularFile == true else { continue }
            let resolvedPath = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard resolvedPath.hasPrefix(prefix) else { throw GizmoPlatformError.invalidPackagePath(url.lastPathComponent) }
            let name = String(resolvedPath.dropFirst(prefix.count))
            if [".revision.json", ".draft.json"].contains(name) { continue }
            let data = try Data(contentsOf: url)
            contents[name] = data.base64EncodedString()
        }
        return GizmoDisk.key(String(decoding: try GizmoDisk.encode(contents), as: UTF8.self))
    }
}
