import Foundation
import GizmateToolAgentCore

struct GizmoLibraryItemSnapshot: Codable, Equatable, Sendable {
    var manifest: GizmoManifestV2
    var activeRevision: String
    var availableRevisions: [String]
    var enabled: Bool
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
    var expectedActiveRevision: String
    var expectedWorkspaceRevision: Int
}

struct GizmoRestoreRequest: Equatable, Sendable {
    var gizmoID: String
    var revision: String?
    var expectedWorkspaceRevision: Int
}

struct GizmoWorkspaceMutation: Equatable, Sendable {
    var expectedRevision: Int
    var operations: [GizmoWorkspaceOperation]
}

struct GizmoOpenRequest: Equatable, Sendable {
    var gizmoID: String
}

enum GizmoLibraryError: Error, Equatable, LocalizedError {
    case missingDraft(String)
    case previewRequired(String)
    case draftFingerprintMismatch
    case provenanceMismatch
    case staleActiveRevision(expected: String?, actual: String?)
    case bundledRevisionRequired(String)
    case disabled(String)

    var errorDescription: String? {
        switch self {
        case .missingDraft: "The staged gizmo is unavailable."
        case .previewRequired: "Run a successful preview before activating this revision."
        case .draftFingerprintMismatch: "The staged gizmo changed after it was inspected."
        case .provenanceMismatch: "An installed gizmo cannot change its provenance."
        case .staleActiveRevision(let expected, let actual):
            "The active revision is \(actual.map { "\"\($0)\"" } ?? "none"), not \(expected.map { "\"\($0)\"" } ?? "none")."
        case .bundledRevisionRequired: "Choose a retained revision to restore this gizmo."
        case .disabled: "This gizmo is disabled."
        }
    }
}

@MainActor
final class GizmoLibraryService {
    typealias Opener = (GizmoPackageSnapshot) throws -> Void
    typealias WorkspaceObserver = (GizmoWorkspaceV1) -> Void
    typealias FallbackPackage = (String) -> GizmoPackageSnapshot?

    let packages: GizmoPackageStore
    let workspace: GizmoWorkspaceStore
    private let opener: Opener
    private let workspaceObserver: WorkspaceObserver
    private let fallbackPackage: FallbackPackage

    init(
        packages: GizmoPackageStore,
        workspace: GizmoWorkspaceStore,
        opener: @escaping Opener = { _ in },
        workspaceObserver: @escaping WorkspaceObserver = { _ in },
        fallbackPackage: @escaping FallbackPackage = { _ in nil }
    ) {
        self.packages = packages
        self.workspace = workspace
        self.opener = opener
        self.workspaceObserver = workspaceObserver
        self.fallbackPackage = fallbackPackage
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
            throw GizmoLibraryError.missingDraft(request.draftID)
        }
        let fallback = fallbackPackage(draft.manifest.id)
        let actual = packages.activeRevision(for: draft.manifest.id) ?? fallback?.manifest.revision
        guard actual == request.expectedActiveRevision else {
            throw GizmoLibraryError.staleActiveRevision(expected: request.expectedActiveRevision, actual: actual)
        }
        guard draft.fingerprint == request.fingerprint else { throw GizmoLibraryError.draftFingerprintMismatch }
        guard draft.previewSucceeded else { throw GizmoLibraryError.previewRequired(request.draftID) }
        if let active = (try? packages.package(draft.manifest.id)) ?? fallback,
           active.manifest.origin != draft.manifest.origin {
            throw GizmoLibraryError.provenanceMismatch
        }
        _ = try packages.save(request.draftID, requiringPreview: true)
        return try snapshot(id: draft.manifest.id)
    }

    @discardableResult
    func delete(_ request: GizmoDeleteRequest) throws -> GizmoLibrarySnapshot {
        let package = (try? packages.package(request.gizmoID)) ?? fallbackPackage(request.gizmoID)
        guard let package else { throw GizmoPlatformError.missingPackage(request.gizmoID) }
        guard package.manifest.revision == request.expectedActiveRevision else {
            throw GizmoLibraryError.staleActiveRevision(
                expected: request.expectedActiveRevision,
                actual: package.manifest.revision
            )
        }
        let before = workspace.snapshot()
        guard before.revision == request.expectedWorkspaceRevision else {
            throw GizmoWorkspaceError.staleRevision(expected: request.expectedWorkspaceRevision, actual: before.revision)
        }
        let operations = cleanupOperations(for: request.gizmoID, workspace: before)

        if package.manifest.origin == .bundled {
            _ = try workspace.apply(
                expectedRevision: request.expectedWorkspaceRevision,
                operations: operations + [.setBundledEnabled(gizmoID: request.gizmoID, enabled: false)]
            )
            workspaceObserver(workspace.snapshot())
            return try snapshot(id: request.gizmoID)
        }

        try packages.delete(request.gizmoID)
        do {
            _ = try workspace.apply(expectedRevision: request.expectedWorkspaceRevision, operations: operations)
            workspaceObserver(workspace.snapshot())
        } catch {
            _ = try? packages.activateRetained(id: request.gizmoID, revision: package.manifest.revision)
            throw error
        }
        return .init(items: [], workspace: workspace.snapshot())
    }

    @discardableResult
    func restore(_ request: GizmoRestoreRequest) throws -> GizmoLibrarySnapshot {
        let before = workspace.snapshot()
        guard before.revision == request.expectedWorkspaceRevision else {
            throw GizmoWorkspaceError.staleRevision(expected: request.expectedWorkspaceRevision, actual: before.revision)
        }

        if let active = (try? packages.package(request.gizmoID)) ?? fallbackPackage(request.gizmoID),
           active.manifest.origin == .bundled {
            _ = try workspace.apply(
                expectedRevision: request.expectedWorkspaceRevision,
                operations: [.setBundledEnabled(gizmoID: request.gizmoID, enabled: true)]
            )
            workspaceObserver(workspace.snapshot())
            return try snapshot(id: request.gizmoID)
        }

        guard let revision = request.revision else {
            throw GizmoLibraryError.bundledRevisionRequired(request.gizmoID)
        }
        _ = try packages.activateRetained(id: request.gizmoID, revision: revision)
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
        let package = (try? packages.package(request.gizmoID)) ?? fallbackPackage(request.gizmoID)
        guard let package else { throw GizmoPlatformError.missingPackage(request.gizmoID) }
        try opener(package)
    }

    private func cleanupOperations(for id: String, workspace: GizmoWorkspaceV1) -> [GizmoWorkspaceOperation] {
        var operations: [GizmoWorkspaceOperation] = []
        for (index, item) in workspace.ring.slots.enumerated() where item == .gizmo(id) {
            operations.append(.setRingSlot(path: [], index: index, item: .empty))
        }
        for folder in workspace.ring.folders {
            for (index, item) in folder.slots.enumerated() where item == .gizmo(id) {
                operations.append(.setRingSlot(path: [folder.id], index: index, item: .empty))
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
            case .setRingSlot, .upsertFolder, .removeFolder:
                break
            case .setEdge(_, let gizmoIDs):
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
        for id in ids where (try? packages.package(id)) == nil && fallbackPackage(id) == nil {
            throw GizmoPlatformError.missingPackage(id)
        }
    }
}
