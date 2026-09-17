import Foundation
import GizmateToolAgentCore

struct GizmoLibraryItemSnapshot: Codable, Equatable, Sendable {
    var manifest: GizmoManifestV2
    var activeRevision: String
    var availableRevisions: [String]
    var enabled: Bool
}

/// A gizmo an edge lists and draws nowhere, and what to do about it.
struct GizmoUnrenderablePlacement: Codable, Equatable, Sendable {
    var gizmoID: String
    var edge: GizmoWorkspaceEdge
    var reason: String
}

/// What shipped under a bundled gizmo's id.
enum GizmoShippedOriginal: Equatable, Sendable {
    /// A package seeded from Resources/Gizmos at this revision.
    case revision(String)
    /// A compatibility entry (a shipped Ring action); an installed package
    /// with its id replaces it.
    case compatibility
}

struct GizmoLibrarySnapshot: Codable, Equatable, Sendable {
    var items: [GizmoLibraryItemSnapshot]
    var workspace: GizmoWorkspaceV1
}

struct GizmoActivateRequest: Equatable, Sendable {
    var draftID: String
    var fingerprint: String
    var expectedActiveRevision: String?
}

struct GizmoDeleteRequest: Equatable, Sendable {
    var gizmoID: String
    /// Both revisions guard what a delete changes, the active pointer and
    /// the workspace, so an installed gizmo needs them. A purge of one that
    /// is already deleted or was only staged changes neither and takes
    /// neither; an expectedActiveRevision there is refused as stale.
    var expectedActiveRevision: String?
    var expectedWorkspaceRevision: Int?
    /// For a gizmo nobody will restore (the eval's cleanup): its revisions
    /// go now rather than in a week. A bundled gizmo is disabled either way.
    var purge = false
}

struct GizmoRestoreRequest: Equatable, Sendable {
    var gizmoID: String
    var revision: String?
    var expectedWorkspaceRevision: Int
    /// Required when the gizmo is active and `revision` would replace it:
    /// a restore is a rollback then, and a rollback without the token
    /// could silently undo another agent's activation (tester1 F21).
    var expectedActiveRevision: String? = nil
}

struct GizmoWorkspaceMutation: Equatable, Sendable {
    var expectedRevision: Int
    var operations: [GizmoWorkspaceOperation]
}

struct GizmoOpenRequest: Equatable, Sendable {
    var gizmoID: String
}

enum GizmoLibraryError: Error, Equatable, LocalizedError {
    case previewRequired(String)
    /// The draft was previewed, and its latest preview failed: a deliberate
    /// check of a refusal, run last, locked the draft behind "preview first"
    /// (tester1 round 6 N5).
    case lastPreviewFailed(String, runID: String, error: String? = nil)
    case draftFingerprintMismatch(String)
    case provenanceMismatch
    case staleActiveRevision(expected: String?, actual: String?)
    case revisionRequired(String, retained: [String])
    case unknownRevision(String, String, retained: [String])
    case disabled(String)

    /// Each message carries the value the caller needs, since the caller
    /// is an agent with nothing but this text (tester1 F18, F22).
    var errorDescription: String? {
        switch self {
        case .previewRequired(let id): "Run a successful preview before activating: call gizmos_run with draftID \(id) first."
        case .lastPreviewFailed(let id, let runID, let error):
            "The latest preview of draft \(id) failed (run \(runID)\(error.map { ": " + $0 } ?? "")), and activation needs the latest preview of this exact draft to pass; earlier passing previews do not count. Call gizmos_run with draftID \(id) and inputs it succeeds on, then gizmos_activate again."
        case .draftFingerprintMismatch(let id): "The fingerprint does not match draft \(id). Pass the fingerprint gizmos_stage returned for it."
        case .provenanceMismatch: "An installed gizmo cannot change its provenance."
        case .staleActiveRevision(let expected, let actual):
            switch (expected, actual) {
            case (nil, let actual?): "The gizmo is installed at active revision \"\(actual)\"; pass expectedActiveRevision \"\(actual)\" to replace it."
            case (_?, nil): "The gizmo is not installed; omit expectedActiveRevision."
            default: "The active revision is \"\(actual ?? "")\", not \"\(expected ?? "")\"."
            }
        case .revisionRequired(let id, let retained):
            "Choose a revision to restore \(id); retained: \(Self.quoted(retained)). Call gizmos_restore again with revision."
        case .unknownRevision(let id, let revision, let retained):
            "\(id) has no retained revision \"\(revision)\"; retained: \(Self.quoted(retained)). Call gizmos_restore again with one of them."
        case .disabled: "This gizmo is disabled."
        }
    }

    private static func quoted(_ values: [String]) -> String { values.map { "\"\($0)\"" }.joined(separator: ", ") }
}

@MainActor
final class GizmoLibraryService {
    typealias Opener = (GizmoPackageSnapshot) throws -> Void
    /// Closes what `Opener` opened for this gizmo id, if anything is open.
    typealias Closer = (String) -> Void
    typealias WorkspaceObserver = (GizmoWorkspaceV1) -> Void
    typealias FallbackPackage = (String) -> GizmoPackageSnapshot?

    let packages: GizmoPackageStore
    let workspace: GizmoWorkspaceStore
    private let opener: Opener
    private let closer: Closer
    private let workspaceObserver: WorkspaceObserver
    private let fallbackPackage: FallbackPackage
    private let shippedOriginal: (String) -> GizmoShippedOriginal?

    init(
        packages: GizmoPackageStore,
        workspace: GizmoWorkspaceStore,
        opener: @escaping Opener = { _ in },
        closer: @escaping Closer = { _ in },
        workspaceObserver: @escaping WorkspaceObserver = { _ in },
        fallbackPackage: @escaping FallbackPackage = { _ in nil },
        shippedOriginal: @escaping (String) -> GizmoShippedOriginal? = { _ in nil }
    ) {
        self.packages = packages
        self.workspace = workspace
        self.opener = opener
        self.closer = closer
        self.workspaceObserver = workspaceObserver
        self.fallbackPackage = fallbackPackage
        self.shippedOriginal = shippedOriginal
    }

    /// The installed package an edge cannot draw: an edge is a row of tabs
    /// that open an app's views, and a tool has none. tester2 found three
    /// tools in the edge arrays that the dock skipped, so the agent believed
    /// them placed and the person saw nothing. Compatibility entries (a
    /// shipped action docked from the Edges page) keep what that page gives.
    func edgeCannotShow(_ id: String) -> GizmoManifestV2? {
        guard let manifest = packages.packages.first(where: { $0.manifest.id == id })?.manifest,
              manifest.experience != .app else { return nil }
        return manifest
    }

    /// Every such gizmo left on an edge, for workspace_inspect to report.
    func unrenderable(in workspace: GizmoWorkspaceV1) -> [GizmoUnrenderablePlacement] {
        GizmoWorkspaceEdge.allCases.flatMap { edge in
            workspace.edges[edge].compactMap { id in
                edgeCannotShow(id).map { manifest in
                    .init(gizmoID: id, edge: edge, reason: "\(id) is a \(manifest.experience.rawValue), and an edge draws only apps, so the \(edge.rawValue) edge lists it and shows nothing. "
                        + "Call workspace_apply with setEdge \(edge.rawValue) leaving it out, and setRingSlot {\"kind\": \"gizmo\", \"id\": \"\(id)\"} at a free index of the ring or a folder.")
                }
            }
        }
    }

    /// Whether a bundled gizmo is no longer what shipped: its seeded revision
    /// is not the active one, or a package overrides its compatibility entry.
    /// Replacing one stays allowed (tester1 F32); it is said, not refused.
    func replacesShipped(_ id: String) -> Bool {
        switch shippedOriginal(id) {
        case .revision(let shipped)?: return packages.activeRevision(for: id).map { $0 != shipped } ?? false
        case .compatibility?: return packages.activeRevision(for: id) != nil
        case nil: return false
        }
    }

    func snapshot(id: String? = nil) throws -> GizmoLibrarySnapshot {
        let state = workspace.snapshot()
        var selected = packages.packages.filter { id == nil || $0.manifest.id == id }
        if let id, selected.isEmpty, let fallback = fallbackPackage(id) { selected = [fallback] }
        let items = selected.map { package in
            GizmoLibraryItemSnapshot(
                manifest: package.manifest,
                activeRevision: package.manifest.revision,
                availableRevisions: packages.retainedRevisions(for: package.manifest.id),
                enabled: !state.disabledBundledGizmos.contains(package.manifest.id)
            )
        }
        if let id, items.isEmpty { throw GizmoPlatformError.missingPackage(id) }
        return .init(items: items, workspace: state)
    }

    @discardableResult
    func activate(_ request: GizmoActivateRequest) throws -> GizmoLibrarySnapshot {
        guard let draft = packages.drafts.first(where: { $0.id == request.draftID }) else {
            throw packages.draftError(request.draftID)
        }
        let fallback = fallbackPackage(draft.manifest.id)
        let actual = packages.activeRevision(for: draft.manifest.id) ?? fallback?.manifest.revision
        guard actual == request.expectedActiveRevision else {
            throw GizmoLibraryError.staleActiveRevision(expected: request.expectedActiveRevision, actual: actual)
        }
        guard draft.fingerprint == request.fingerprint else { throw GizmoLibraryError.draftFingerprintMismatch(request.draftID) }
        guard draft.previewSucceeded else {
            if let runID = draft.previewRunID { throw GizmoLibraryError.lastPreviewFailed(request.draftID, runID: runID) }
            throw GizmoLibraryError.previewRequired(request.draftID)
        }
        if let active = (try? packages.package(draft.manifest.id)) ?? fallback,
           active.manifest.origin != draft.manifest.origin {
            throw GizmoLibraryError.provenanceMismatch
        }
        _ = try packages.save(request.draftID, requiringPreview: true)
        return try snapshot(id: draft.manifest.id)
    }

    @discardableResult
    func delete(_ request: GizmoDeleteRequest) throws -> GizmoLibrarySnapshot {
        if let stranded = packages.unavailable.first(where: { $0.id == request.gizmoID }) {
            return try deleteUnavailable(stranded, request)
        }
        let package = (try? packages.package(request.gizmoID)) ?? fallbackPackage(request.gizmoID)
        guard let package else { return try purgeUninstalled(request) }
        let expectedWorkspaceRevision = try requireRevisions(request, active: package.manifest.revision)
        let before = workspace.snapshot()
        let operations = cleanupOperations(for: request.gizmoID, workspace: before)
        let placement = GizmoRemovedPlacement(of: request.gizmoID, in: before)

        if package.manifest.origin == .bundled {
            _ = try workspace.apply(
                expectedRevision: expectedWorkspaceRevision,
                operations: operations + [.setBundledEnabled(gizmoID: request.gizmoID, enabled: false)]
            )
            workspaceObserver(workspace.snapshot())
            try rememberPlacement(placement, of: request.gizmoID)
            return try snapshot(id: request.gizmoID)
        }

        try packages.delete(request.gizmoID)
        do {
            _ = try workspace.apply(expectedRevision: expectedWorkspaceRevision, operations: operations)
            workspaceObserver(workspace.snapshot())
        } catch {
            _ = try? packages.activateRetained(id: request.gizmoID, revision: package.manifest.revision)
            throw error
        }
        if request.purge { try purge(request.gizmoID) } else { try rememberPlacement(placement, of: request.gizmoID) }
        return .init(items: [], workspace: workspace.snapshot())
    }

    /// A bundled package the app no longer ships (Reading Inbox, 2026-09-17):
    /// disabling keeps gizmos_restore's way back to what shipped, and nothing
    /// ships, so it goes the way a deleted gizmo goes, placements and disabled
    /// mark included, with its revisions purged. The mark is cleared while
    /// the package is still there to validate the operation.
    func retireUnshipped(_ id: String) throws {
        guard let package = try? packages.package(id), package.manifest.origin == .bundled else { return }
        let before = workspace.snapshot()
        var operations = cleanupOperations(for: id, workspace: before)
        if before.disabledBundledGizmos.contains(id) { operations.append(.setBundledEnabled(gizmoID: id, enabled: true)) }
        _ = try workspace.apply(expectedRevision: before.revision, operations: operations)
        workspaceObserver(workspace.snapshot())
        try packages.delete(id)
        try purge(id)
    }

    /// Everything a tombstone keeps for gizmos_restore, and every draft
    /// staged for the id, gone now.
    private func purge(_ id: String) throws {
        try packages.purge(id)
        forgetPlacement(of: id)
    }

    /// The two revisions a delete of an installed gizmo acts at, checked
    /// against what is; answers the workspace revision to apply at.
    private func requireRevisions(_ request: GizmoDeleteRequest, active: String) throws -> Int {
        guard let expected = request.expectedActiveRevision else {
            throw GizmoPlatformError.execution("\(request.gizmoID) is installed at active revision \"\(active)\"; pass expectedActiveRevision \"\(active)\" to delete it.")
        }
        guard expected == active else { throw GizmoLibraryError.staleActiveRevision(expected: expected, actual: active) }
        let actual = workspace.snapshot().revision
        guard let expectedWorkspace = request.expectedWorkspaceRevision else {
            throw GizmoPlatformError.execution("Supply expectedWorkspaceRevision: deleting \(request.gizmoID) takes it off the ring and the edges. Call workspace_inspect and pass its revision.")
        }
        guard expectedWorkspace == actual else { throw GizmoWorkspaceError.staleRevision(expected: expectedWorkspace, actual: actual) }
        return expectedWorkspace
    }

    /// A gizmo that is not installed can only be purged: a tombstone and a
    /// draft never activated changed nothing on the workspace and have no
    /// active pointer. It used to ask for an active revision a tombstone
    /// does not have, then say the gizmo inspect had just found did not
    /// exist (tester1 round 13 N2). Without purge, one wording says what the
    /// id still holds, for either.
    private func purgeUninstalled(_ request: GizmoDeleteRequest) throws -> GizmoLibrarySnapshot {
        let id = request.gizmoID
        let retained = packages.retainedRevisions(for: id)
        let staged = packages.stagedDrafts(for: id)
        guard !retained.isEmpty || !staged.isEmpty else { throw GizmoPlatformError.missingPackage(id) }
        guard request.purge else {
            var held: [String] = []
            if !retained.isEmpty {
                let expiry = packages.expiry(for: id).map { " until " + ISO8601DateFormatter().string(from: $0) } ?? ""
                held.append((retained.count == 1 ? "revision " : "revisions ") + retained.map { "\"\($0)\"" }.joined(separator: ", ") + expiry)
            }
            if !staged.isEmpty { held.append("\(staged.count) \(staged.count == 1 ? "draft" : "drafts") never activated") }
            let them = retained.count + staged.count == 1 ? "it" : "them"
            let restore = retained.isEmpty ? "" : ", or gizmos_restore to bring the gizmo back"
            throw GizmoPlatformError.execution("\(id) is not installed, so there is nothing to delete; it holds \(held.joined(separator: " and ")). Call gizmos_delete with purge true to remove \(them) now, with every run, artifact and state of \(id)\(restore).")
        }
        if let expected = request.expectedActiveRevision {
            throw GizmoLibraryError.staleActiveRevision(expected: expected, actual: nil)
        }
        // Optional, since a purge here changes no placement, but a revision
        // given is checked like every write's: a purge at 1 against 625 went
        // through without a word (tester1 rounds 14 and 20, N2).
        if let expected = request.expectedWorkspaceRevision, case let actual = workspace.snapshot().revision, expected != actual {
            throw GizmoWorkspaceError.staleRevision(expected: expected, actual: actual)
        }
        try purge(id)
        return .init(items: [], workspace: workspace.snapshot())
    }

    /// The one call that acts on an unavailable gizmo: the same revision
    /// checks as any delete, the workspace first because an active pointer
    /// this build cannot decode cannot be put back if the write fails.
    private func deleteUnavailable(_ stranded: GizmoUnavailablePackage, _ request: GizmoDeleteRequest) throws -> GizmoLibrarySnapshot {
        let expectedWorkspaceRevision = try requireRevisions(request, active: stranded.revision)
        let before = workspace.snapshot()
        let placement = GizmoRemovedPlacement(of: request.gizmoID, in: before)
        _ = try workspace.apply(expectedRevision: expectedWorkspaceRevision, operations: cleanupOperations(for: request.gizmoID, workspace: before))
        workspaceObserver(workspace.snapshot())
        try packages.delete(request.gizmoID)
        if request.purge { try purge(request.gizmoID) } else { try rememberPlacement(placement, of: request.gizmoID) }
        return .init(items: [], workspace: workspace.snapshot())
    }

    @discardableResult
    func restore(_ request: GizmoRestoreRequest) throws -> GizmoLibrarySnapshot {
        let before = workspace.snapshot()
        guard before.revision == request.expectedWorkspaceRevision else {
            throw GizmoWorkspaceError.staleRevision(expected: request.expectedWorkspaceRevision, actual: before.revision)
        }
        if let stranded = packages.unavailable.first(where: { $0.id == request.gizmoID }) {
            throw GizmoPlatformError.unavailable(request.gizmoID, reason: stranded.reason)
        }

        var placement = rememberedPlacement(of: request.gizmoID)?.restoreOperations(for: request.gizmoID, in: before) ?? []
        // A tool that was on an edge before this rule is put back on its ring
        // slots only; an edge would list it and draw nothing.
        let retainedManifest = request.revision.flatMap { try? packages.package(request.gizmoID, revision: $0).manifest }
        if ((try? packages.package(request.gizmoID).manifest) ?? retainedManifest).map({ $0.experience != .app }) == true {
            placement.removeAll { operation in
                switch operation {
                case .setEdge, .setDismissal: return true
                default: return false
                }
            }
        }
        if let active = (try? packages.package(request.gizmoID)) ?? fallbackPackage(request.gizmoID),
           active.manifest.origin == .bundled {
            // Without a revision, a replaced bundled gizmo gets what shipped
            // back; with one, it rolls to that retained revision.
            let original = request.revision == nil && replacesShipped(request.gizmoID) ? shippedOriginal(request.gizmoID) : nil
            if original != nil || request.revision != nil, let installed = packages.activeRevision(for: request.gizmoID),
               installed != request.expectedActiveRevision {
                throw GizmoLibraryError.staleActiveRevision(expected: request.expectedActiveRevision, actual: installed)
            }
            if let revision = request.revision {
                let retained = packages.retainedRevisions(for: request.gizmoID)
                guard retained.contains(revision) else { throw GizmoLibraryError.unknownRevision(request.gizmoID, revision, retained: retained) }
            }
            _ = try workspace.apply(
                expectedRevision: request.expectedWorkspaceRevision,
                operations: [.setBundledEnabled(gizmoID: request.gizmoID, enabled: true)] + placement
            )
            do {
                switch (original, request.revision) {
                case (.revision(let shipped)?, _): _ = try packages.activateRetained(id: request.gizmoID, revision: shipped)
                case (.compatibility?, _): try packages.delete(request.gizmoID)
                case (nil, let revision?): _ = try packages.activateRetained(id: request.gizmoID, revision: revision)
                case (nil, nil): break
                }
            } catch {
                try? workspace.restore(before)
                throw error
            }
            workspaceObserver(workspace.snapshot())
            forgetPlacement(of: request.gizmoID)
            return try snapshot(id: request.gizmoID)
        }

        let retained = packages.retainedRevisions(for: request.gizmoID)
        guard !retained.isEmpty else { throw GizmoPlatformError.missingPackage(request.gizmoID) }
        guard let revision = request.revision else {
            throw GizmoLibraryError.revisionRequired(request.gizmoID, retained: retained)
        }
        guard retained.contains(revision) else {
            throw GizmoLibraryError.unknownRevision(request.gizmoID, revision, retained: retained)
        }
        if let active = packages.activeRevision(for: request.gizmoID), active != request.expectedActiveRevision {
            throw GizmoLibraryError.staleActiveRevision(expected: request.expectedActiveRevision, actual: active)
        }
        // Placement first: the workspace can be put back if activation fails,
        // an activation cannot be undone if the workspace write fails.
        if !placement.isEmpty { _ = try workspace.apply(expectedRevision: request.expectedWorkspaceRevision, operations: placement) }
        do { _ = try packages.activateRetained(id: request.gizmoID, revision: revision) } catch {
            if !placement.isEmpty { try? workspace.restore(before) }
            throw error
        }
        if !placement.isEmpty { workspaceObserver(workspace.snapshot()) }
        forgetPlacement(of: request.gizmoID)
        return try snapshot(id: request.gizmoID)
    }

    @discardableResult
    func applyWorkspace(_ request: GizmoWorkspaceMutation) throws -> GizmoWorkspaceV1 {
        try validateKnownGizmos(request.operations)
        let snapshot = try workspace.apply(expectedRevision: request.expectedRevision, operations: request.operations)
        workspaceObserver(snapshot)
        return snapshot
    }

    func open(_ request: GizmoOpenRequest) throws {
        let state = workspace.snapshot()
        guard !state.disabledBundledGizmos.contains(request.gizmoID) else {
            throw GizmoLibraryError.disabled(request.gizmoID)
        }
        if let stranded = packages.unavailable.first(where: { $0.id == request.gizmoID }) {
            throw GizmoPlatformError.unavailable(request.gizmoID, reason: stranded.reason)
        }
        let package = (try? packages.package(request.gizmoID)) ?? fallbackPackage(request.gizmoID)
        guard let package else { throw GizmoPlatformError.missingPackage(request.gizmoID) }
        try opener(package)
    }

    /// The counterpart of `open` (tester1 round 5, N7): an agent that opened
    /// a resident to look at it can put it away again. Nothing to check: a
    /// gizmo that is not open, or does not exist, closes to nothing.
    func close(_ request: GizmoOpenRequest) {
        closer(request.gizmoID)
    }

    /// The launch sweep: every tombstone past its week goes, with where it
    /// lived. Says which, for the log.
    @discardableResult
    func purgeExpired(now: Date = Date()) -> [String] {
        let purged = packages.purgeExpired(now: now)
        for id in purged { forgetPlacement(of: id) }
        return purged
    }

    private var placementsDirectory: URL { workspace.fileURL.deletingLastPathComponent().appendingPathComponent("RemovedPlacements", isDirectory: true) }
    private func placementFile(of id: String) -> URL { placementsDirectory.appendingPathComponent(GizmoDisk.key(id) + ".json") }

    private func rememberPlacement(_ placement: GizmoRemovedPlacement, of id: String) throws {
        try GizmoDisk.write(placement, to: placementFile(of: id))
    }

    func rememberedPlacement(of id: String) -> GizmoRemovedPlacement? {
        try? GizmoDisk.read(GizmoRemovedPlacement.self, from: placementFile(of: id))
    }

    private func forgetPlacement(of id: String) {
        try? FileManager.default.removeItem(at: placementFile(of: id))
    }

    private func cleanupOperations(for id: String, workspace: GizmoWorkspaceV1) -> [GizmoWorkspaceOperation] {
        var operations: [GizmoWorkspaceOperation] = []
        for (index, item) in workspace.ring.slots.enumerated() where item == .gizmo(id) {
            operations.append(.setRingSlot(path: [], index: index, item: .empty))
        }
        // A folder's path from the root, not [its id]: for a folder inside
        // More that path led nowhere, and the delete failed (the stranger
        // eval's cleanup, 2026-09-16). A folder no slot shows has no path,
        // so it is rewritten without the gizmo.
        let paths = GizmoWorkspaceStore.folderPathsByID(workspace.ring)
        for folder in workspace.ring.folders where folder.slots.contains(.gizmo(id)) {
            guard let path = paths[folder.id] else {
                var emptied = folder
                emptied.slots = folder.slots.map { $0 == .gizmo(id) ? .empty : $0 }
                operations.append(.upsertFolder(emptied))
                continue
            }
            for (index, item) in folder.slots.enumerated() where item == .gizmo(id) {
                operations.append(.setRingSlot(path: path, index: index, item: .empty))
            }
        }
        for edge in GizmoWorkspaceEdge.allCases {
            let remaining = workspace.edges[edge].filter { $0 != id }
            if remaining != workspace.edges[edge] { operations.append(.setEdge(edge: edge, gizmoIDs: remaining)) }
        }
        if workspace.edges.dismissalByGizmo[id] != nil {
            operations.append(.setDismissal(gizmoID: id, dismissal: nil))
        }
        if workspace.shortcuts[id] != nil { operations.append(.setShortcut(gizmoID: id, shortcut: nil)) }
        if workspace.overrides[id] != nil { operations.append(.setOverride(gizmoID: id, override: nil)) }
        return operations
    }

    private func validateKnownGizmos(_ operations: [GizmoWorkspaceOperation]) throws {
        var ids: Set<String> = []
        for operation in operations {
            switch operation {
            case .setRingSlot(_, _, .gizmo(let id)):
                ids.insert(id)
            case .upsertFolder(let folder):
                // The same check setRingSlot gets: a folder edit must not
                // carry a gizmo that no longer exists back into the ring (N6).
                for case .gizmo(let id) in folder.slots { ids.insert(id) }
            case .setRingSlot, .removeFolder:
                break
            case .setEdge(let edge, let gizmoIDs):
                if let tool = gizmoIDs.lazy.compactMap({ self.edgeCannotShow($0) }).first {
                    throw GizmoPlatformError.execution("setEdge \(edge.rawValue): \(tool.id) is a \(tool.experience.rawValue), and an edge draws only apps (experience app), so it would be listed there and shown nowhere. "
                        + "Leave it out of gizmoIDs and put it on the ring: setRingSlot {\"kind\": \"gizmo\", \"id\": \"\(tool.id)\"} at a free root index, or at path [folderID] in a folder.")
                }
                ids.formUnion(gizmoIDs)
            case .setDismissal(let id, _), .setShortcut(let id, _), .setOverride(let id, _):
                ids.insert(id)
            case .setBundledEnabled(let id, _):
                let package = (try? packages.package(id)) ?? fallbackPackage(id)
                guard package?.manifest.origin == .bundled else {
                    throw GizmoPlatformError.execution("Only bundled gizmos can be enabled or disabled.")
                }
                ids.insert(id)
            }
        }
        // An unavailable gizmo is still the user's: its slot may be kept or
        // moved, which is not the dangling id N6 refuses.
        let stranded = Set(packages.unavailable.map(\.id))
        // The folder hub is the one resident that is no package: a shipped
        // shelf the Edges page places by this id, so an agent may too
        // (2026-09-17: "put the folder hub on the top edge" was refused).
        let residents: Set<String> = [ToolRef.folderHub.storageID]
        for id in ids where !stranded.contains(id) && !residents.contains(id) && (try? packages.package(id)) == nil && fallbackPackage(id) == nil {
            // An apply chained after a refused activation read "No gizmo … exists"
            // for the gizmo the agent had just staged (tester1 round 6, request 6).
            if let draft = packages.drafts.last(where: { $0.manifest.id == id }) {
                throw GizmoPlatformError.execution("\(id) is staged as draft \(draft.id) and not installed, and only an installed gizmo can be placed. Call gizmos_activate with draftID \(draft.id) and fingerprint \(draft.fingerprint), then workspace_apply again.")
            }
            throw GizmoPlatformError.missingPackage(id)
        }
    }
}
