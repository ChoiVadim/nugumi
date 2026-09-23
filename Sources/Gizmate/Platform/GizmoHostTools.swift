import Foundation
import GizmateToolAgentCore

/// Per-conversation grants are separate from provider transcripts. A resumed
/// session sees the same explicitly attached and produced artifacts.
@MainActor
final class GizmoHostTools {
    private struct Grants: Codable {
        var artifacts: Set<String> = []
        var drafts: Set<String> = []
    }
    let platform: GizmoPlatform
    let library: GizmoLibraryService
    /// The agent's Settings access; nil in a process with no settings host.
    let settings: GizmateSettingsBridge?
    /// Told when a session activates a package over a bundled gizmo, with the
    /// package and the session: the app records it in Insights (tester1 F32).
    var onBundledReplaced: @MainActor (GizmoManifestV2, String) -> Void = { _, _ in }
    private var grants: [String: Grants] = [:]

    init(platform: GizmoPlatform, library: GizmoLibraryService? = nil, settings: GizmateSettingsBridge? = nil) {
        self.platform = platform
        self.settings = settings
        self.library = library ?? GizmoLibraryService(
            packages: platform.packages,
            workspace: GizmoWorkspaceStore(root: platform.root),
            fallbackPackage: { [weak platform] id in try? platform?.package(id) },
            shippedOriginal: { [weak platform] id in platform?.shippedOriginal(of: id) }
        )
    }

    func attach(_ references: [GizmoArtifactReferenceV2], to sessionID: String) throws {
        var value = try permissions(sessionID)
        for reference in references {
            _ = try platform.artifacts.artifact(reference)
            value.artifacts.insert(reference.id)
        }
        try save(value, sessionID: sessionID)
    }

    func handle(_ method: String, params: GizmoValueV2, sessionID: String) async throws -> GizmoValueV2 {
        do { return try await dispatch(method, params: params, sessionID: sessionID) }
        catch { throw Self.actionable(error, method: method) }
    }

    /// A conflict names the revision the caller must fetch and the call that
    /// fetches it. The stores say what is; only this layer knows the tools.
    private static func actionable(_ error: Error, method: String) -> Error {
        switch error {
        case GizmoWorkspaceError.staleRevision:
            // workspace_apply calls it expectedRevision; delete and restore, expectedWorkspaceRevision.
            let parameter = method == "workspace.apply" ? "expectedRevision" : "expectedWorkspaceRevision"
            return GizmoPlatformError.execution(error.localizedDescription + " Call workspace_inspect and retry with its revision as \(parameter).")
        case GizmoLibraryError.staleActiveRevision(.some, .some):
            return GizmoPlatformError.execution(error.localizedDescription + " Call gizmos_inspect and retry with its activeRevision as expectedActiveRevision.")
        case GizmoPlatformError.staleStateRevision:
            return GizmoPlatformError.execution(error.localizedDescription + " Call state_read and retry with its revision as expectedRevision.")
        case GizmoPlatformError.stateNotWritten:
            return GizmoPlatformError.execution(error.localizedDescription + " Call state_read to see what it holds now.")
        case GizmoPlatformError.stateShape where method == "state.update":
            return GizmoPlatformError.execution(error.localizedDescription + " Call state_update again with a value shaped like the app's default state.")
        default:
            return error
        }
    }

    private func dispatch(_ method: String, params: GizmoValueV2, sessionID: String) async throws -> GizmoValueV2 {
        try Task.checkCancellation()
        try params.validate()
        var grant = try permissions(sessionID)
        switch method {
        case "gizmos.list":
            let workspace = library.workspace.snapshot()
            let installed = Set(platform.packages.packages.map(\.manifest.id))
            var entries = platform.catalog.map { manifest -> GizmoValueV2 in
                var entry = Self.listEntry(manifest, reachable: Self.reachable(manifest, in: workspace, isPackage: installed.contains(manifest.id)),
                                           enabled: !workspace.disabledBundledGizmos.contains(manifest.id)).objectValue ?? [:]
                if library.replacesShipped(manifest.id) { entry["replacedBundled"] = .bool(true) }
                return .object(entry)
            }
            // A deleted gizmo is still restorable; a later session has to be
            // able to find its id here (tester1 F19). A bundled one restored to
            // what shipped is listed once, as itself. Tombstones come only when
            // asked for: an eval run leaves fifteen, and they were 89% of an
            // 87K list every stranger's agent reads first (tester1 round 10 N6).
            // The reply counts what it left out, so a restore knows to ask.
            let listed = Set(platform.catalog.map(\.id))
            let includeDeleted = params["includeDeleted"]?.boolValue ?? false
            var omitted = 0
            for id in platform.packages.deletedIDs() where !listed.contains(id) {
                let retained = platform.packages.retainedRevisions(for: id)
                guard let latest = retained.last else { continue }
                guard includeDeleted else { omitted += 1; continue }
                guard let manifest = try? platform.packages.package(id, revision: latest).manifest else { continue }
                var entry = Self.listEntry(manifest, reachable: false, enabled: false).objectValue ?? [:]
                entry["deleted"] = .bool(true)
                entry["availableRevisions"] = .array(retained.map(GizmoValueV2.string))
                if let expiry = platform.packages.expiry(for: id) { entry["expiresAt"] = .string(Self.timestamp(expiry)) }
                entries.append(.object(entry))
            }
            // Never silently absent (tester1 F39): the slot it holds is the
            // user's, and the reason is the whole of what an agent can do.
            for stranded in platform.packages.unavailable {
                entries.append(Self.unavailableEntry(stranded, reachable: workspace.places(stranded.id), workspaceRevision: workspace.revision))
            }
            var reply: [String: GizmoValueV2] = ["gizmos": .array(entries)]
            if omitted > 0 {
                reply["deletedOmitted"] = .number(Double(omitted))
                reply["next"] = .string("\(omitted) deleted gizmo\(omitted == 1 ? " is" : "s are") not listed. gizmos_list with includeDeleted true lists \(omitted == 1 ? "it" : "them") with the revisions gizmos_restore can bring back.")
            }
            return .object(reply)
        case "gizmos.inspect":
            let gizmoID = try string("gizmoID", in: params)
            if let stranded = platform.packages.unavailable.first(where: { $0.id == gizmoID }) {
                let workspace = library.workspace.snapshot()
                return Self.unavailableEntry(stranded, reachable: workspace.places(gizmoID), workspaceRevision: workspace.revision)
            }
            // A deleted gizmo keeps its revisions; inspect is how an agent in
            // a later session learns which one to restore (tester1 F19).
            if (try? platform.package(gizmoID)) == nil, case let retained = platform.packages.retainedRevisions(for: gizmoID), !retained.isEmpty {
                let latest = try platform.packages.package(gizmoID, revision: retained[retained.count - 1])
                // A tombstone always has an expiry; the map is for the type.
                let expires = platform.packages.expiry(for: gizmoID).map(Self.timestamp) ?? "its expiry"
                return .object([
                    "manifest": try .init(encoding: latest.manifest),
                    "deleted": .bool(true),
                    "activeRevision": .null,
                    "availableRevisions": .array(retained.map(GizmoValueV2.string)),
                    "expiresAt": .string(expires),
                    "workspaceRevision": .number(Double(library.workspace.snapshot().revision)),
                    "next": .string("\(gizmoID) is deleted, and its revisions are kept until \(expires). Call gizmos_restore with one of availableRevisions at workspaceRevision to bring it back before then."),
                ])
            }
            // A gizmo only ever staged is a draft, and "No gizmo … exists" sent
            // the agent that staged it to stage it again (tester1 rounds 14
            // and 20, N2). It answers like any inspect (round 21): the newest
            // draft's manifest and files, so a later session reads back what
            // an earlier one staged, with every draft and the calls for them.
            if (try? platform.package(gizmoID)) == nil, case let staged = platform.packages.stagedDrafts(for: gizmoID), !staged.isEmpty {
                let newest = Self.newestFirst(staged)
                let draft = newest[0]
                return .object([
                    "manifest": try .init(encoding: draft.manifest),
                    "files": try Self.entryFiles(of: .init(manifest: draft.manifest, directory: draft.directory)),
                    "staged": .bool(true),
                    "draftID": .string(draft.id),
                    "fingerprint": .string(draft.fingerprint),
                    "drafts": .array(newest.map(Self.draftEntry)),
                    "activeRevision": .null,
                    "availableRevisions": .array([]),
                    "workspaceRevision": .number(Double(library.workspace.snapshot().revision)),
                    "next": .string(Self.stagedOnly(gizmoID, drafts: newest)),
                ])
            }
            let snapshot = try platform.package(gizmoID)
            let librarySnapshot = try library.snapshot(id: snapshot.manifest.id)
            let item = try requiredLibraryItem(librarySnapshot)
            return .object([
                "manifest": try .init(encoding: snapshot.manifest),
                "files": try Self.entryFiles(of: snapshot),
                "activeRevision": .string(item.activeRevision),
                "availableRevisions": try .init(encoding: item.availableRevisions),
                "enabled": .bool(item.enabled),
                "editable": .bool(true),
                "deletable": .bool(true),
                "replacedBundled": .bool(library.replacesShipped(gizmoID)),
                "secrets": Self.secretsEntry(snapshot.manifest, store: platform.secrets),
                "workspaceRevision": .number(Double(librarySnapshot.workspace.revision)),
                "workspace": try .init(encoding: librarySnapshot.workspace),
            ])
        // Write-only, and gizmo-scoped rather than a Settings page value, so
        // it is the library's call rather than settings_apply's. The reply
        // says set or not set and never the value, which is the whole point:
        // a token that is never read back is a token an agent cannot echo.
        case "gizmos.secret":
            let gizmoID = try string("gizmoID", in: params)
            let name = try string("name", in: params)
            // A draft takes its key too: activation needs a passing preview,
            // and a python preview whose secret has no value fails before the
            // script starts. Refusing a draft made every new keyed gizmo
            // impossible to install, and judging by the installed revision
            // alone did the same to a new secret in a later revision.
            let installed = try? platform.package(gizmoID).manifest
            let draft = Self.newestFirst(platform.packages.stagedDrafts(for: gizmoID)).first?.manifest
            var candidates = [draft, installed].compactMap { $0 }
            // Neither exists: the store's own "No gizmo" error names the call to use.
            if candidates.isEmpty { candidates = [try platform.package(gizmoID).manifest] }
            guard let manifest = candidates.first(where: { $0.secrets.contains(name) }) else {
                let declared = candidates[0].secrets
                throw GizmoPlatformError.execution("\(gizmoID) declares no secret named \"\(name)\"; it declares \(declared.isEmpty ? "none" : declared.joined(separator: ", ")). A secret is handed to a script only when the manifest names it, so add it to the manifest's secrets and stage that revision first.")
            }
            let value = params["value"] ?? .null
            if value == .null {
                platform.secrets.clear(name, for: gizmoID)
            } else {
                guard let text = value.stringValue else {
                    throw GizmoPlatformError.execution("value is \(value.kindName); a secret's value is text, or null to clear it.")
                }
                try platform.secrets.set(text, named: name, for: gizmoID)
            }
            return .object([
                "gizmoID": .string(gizmoID),
                "secrets": Self.secretsEntry(manifest, store: platform.secrets),
            ])
        // A background run outlives the call that started it, so there has to
        // be a way to ask after it. With no runID it is the recent ones,
        // newest first, which is how a later session finds what an earlier
        // one started.
        case "runs.inspect":
            if let runID = params["runID"]?.stringValue {
                guard let run = platform.runs.runs.first(where: { $0.id == runID }) else {
                    throw GizmoPlatformError.execution("No run \"\(runID)\" is on this Mac. runs_inspect with no runID lists the recent ones, newest first.")
                }
                var entry = try Self.runEntry(run, platform: platform)
                if run.status == .succeeded {
                    entry["artifacts"] = try .init(encoding: run.outputs.values.map { try platform.artifacts.artifact($0) })
                }
                if let logs = platform.logs[run.id] { entry["logs"] = .string(logs) }
                return .object(entry)
            }
            let limit = (params["limit"]?.numberValue).map { Int(max(1, $0)) } ?? 20
            let recent = platform.runs.runs.sorted { ($0.updatedAt ?? "") > ($1.updatedAt ?? "") }.prefix(limit)
            return .object(["runs": .array(try recent.map { .object(try Self.runEntry($0, platform: platform)) })])
        case "runs.cancel":
            let runID = try string("runID", in: params)
            guard let run = platform.runs.runs.first(where: { $0.id == runID }) else {
                throw GizmoPlatformError.execution("No run \"\(runID)\" is on this Mac.")
            }
            guard platform.isRunning(runID) else {
                return .object(["run": try .init(encoding: run), "stopped": .bool(false),
                                "next": .string("That run is already \(run.status.rawValue); there was nothing to stop.")])
            }
            platform.cancel(runID)
            return .object(["runID": .string(runID), "stopped": .bool(true),
                            "next": .string("Asked it to stop. Call runs_inspect with that runID: the script and everything it started are stopped, and the run ends cancelled.")])
        case "components.list":
            return .object(["components": try .init(encoding: GizmoComponentCatalog.components), "kit": .string(GizmoComponentCatalog.kitRule),
                            "guide": .string(MCPInstructions.guidePointer)])
        case "capabilities.list":
            // Availability is this copy's, now: the catalog is static, the
            // Calendar usage description and the Screen Recording grant are not.
            var native: [String: GizmoValueV2] = [:]
            var unavailable: [String: GizmoValueV2] = [:]
            for (name, contract) in GizmoComponentCatalog.nativeCapabilities {
                var entry = try GizmoValueV2(encoding: contract).objectValue ?? [:]
                let reason = platform.unavailableReason(for: name)
                entry["available"] = .bool(reason == nil)
                if let reason {
                    entry["reason"] = .string(reason)
                    unavailable[name] = .string(reason)
                }
                native[name] = .object(entry)
            }
            for acquisition in GizmoComponentCatalog.acquisitions {
                if let reason = platform.unavailableReason(for: acquisition) { unavailable[acquisition] = .string(reason) }
            }
            return .object(["native": .object(native),
                            "acquisitions": try .init(encoding: GizmoComponentCatalog.acquisitions),
                            "unavailable": .object(unavailable),
                            "runtimes": .array(GizmoRuntimeV2.allCases.map { .string($0.rawValue) }),
                            "permissions": try .init(encoding: GizmoComponentCatalog.permissions),
                            "guide": .string(MCPInstructions.guidePointer)])
        case "gizmos.stage":
            guard let payload = params["manifest"] else { throw GizmoPlatformError.execution("Supply manifest and files.") }
            // A revision on disk may still carry a removed field and is read
            // without it; a new manifest is told, rather than staging a field
            // that does nothing.
            if let retired = payload.objectValue?.keys.first(where: GizmoManifestV2.retiredKeys.contains) {
                throw GizmoPlatformError.execution("$.\(retired): Gizmate no longer has \(retired). An edge tab shows only its icon, and what the app has to say is in its panel. Remove the key and call gizmos_stage again.")
            }
            let manifest: GizmoManifestV2
            do { manifest = try payload.decode(GizmoManifestV2.self) } catch let error as DecodingError {
                throw GizmoPlatformError.execution(GizmoDecodingDiagnostic.message(error, definition: "GizmoManifestV2")
                    + ". Fix the manifest and call gizmos_stage again; the schema is in capabilities_list.")
            }
            try manifest.validate()
            try GizmoComponentCatalog.validate(manifest)
            // A capability this copy cannot run is refused here, with the reason
            // capabilities_list gives, not at the first preview after the build.
            // The operation's own native capability, and the ones its outputs'
            // deliveries run: a record with delivery calendar writes Calendar.
            // A delivery is refused by its output, since the capability behind
            // it is nowhere in the manifest (tester1 round 11, N3).
            for operation in manifest.operations {
                if operation.execution.runtime == .native, let capability = operation.execution.capability,
                   let reason = platform.unavailableReason(for: capability) {
                    throw GizmoPlatformError.execution("Operation \"\(operation.id)\" uses \(capability), which is not available on this copy of Gizmate: \(reason) capabilities_list says available: false for it; build without it.")
                }
                for output in operation.outputs {
                    guard let delivery = output.delivery else { continue }
                    let capability = GizmoPlatform.capability(of: delivery)
                    if let reason = platform.unavailableReason(for: capability) {
                        throw GizmoPlatformError.execution("output \"\(output.name)\" of operation \"\(operation.id)\" has delivery \(delivery.rawValue), which runs \(capability), and that is not available on this copy of Gizmate: \(reason) Remove the delivery, or keep the \(output.type.rawValue) and deliver it another way, then call gizmos_stage again.")
                    }
                }
            }
            for operation in manifest.operations { try platform.checkPromptModelSees(operation, staging: true) }
            // The folder is read here rather than in the catalog, which is
            // pure: this is the layer that already asks the world whether a
            // capability can be served. A watcher that quietly watches
            // nothing would never reach the agent, since a preview runs the
            // operation and never the watch.
            if let path = manifest.lifecycle?.watch?.path, manifest.lifecycle?.onPathChange != nil,
               let reason = GizmoPathTrigger.unwatchableReason(path) {
                throw GizmoPlatformError.execution("lifecycle watches \(path), but \(reason). Watch a folder that is there, or have the gizmo make it before it is placed, then call gizmos_stage again.")
            }
            if let installed = try? platform.package(manifest.id) {
                guard manifest.origin == installed.manifest.origin else {
                    throw GizmoPlatformError.execution("An installed gizmo cannot change its origin.")
                }
            } else {
                guard manifest.origin == .user else {
                    throw GizmoPlatformError.execution("New gizmos must have origin user.")
                }
            }
            var files: [String: Data] = [:]
            for (name, value) in params["files"]?.objectValue ?? [:] {
                guard let text = value.stringValue else { throw GizmoPlatformError.execution("Package files must be UTF-8 text.") }
                files[name] = Data(text.utf8)
            }
            // An SF Symbol name has dots too ("doc.on.clipboard"), so only a
            // picture's own extension marks a file Gizmate cannot take.
            if let icon = manifest.icon, ["png", "jpg", "jpeg", "pdf", "icns"].contains((icon as NSString).pathExtension.lowercased()) {
                throw GizmoPlatformError.execution("icon \"\(icon)\" is a file Gizmate cannot draw: a package file is text, so an icon file is an .svg. Stage the mark as icon.svg, or use an SF Symbol name.")
            }
            if let icon = manifest.icon, GizmoIconFile.isFile(icon), files[icon] == nil {
                throw GizmoPlatformError.execution("icon names \"\(icon)\", which is not among the package files (\(files.keys.sorted().joined(separator: ", "))). Add the .svg to files, or use an SF Symbol name.")
            }
            try GizmoScriptScan.validate(manifest, files: files)
            let draft = try platform.packages.stage(manifest, files: files)
            grant.drafts.insert(draft.id)
            try save(grant, sessionID: sessionID)
            let reply: [String: GizmoValueV2] = ["draftID": .string(draft.id), "manifest": try .init(encoding: draft.manifest),
                                                 "fingerprint": .string(draft.fingerprint),
                                                 "validation": .object(["schema": .bool(true), "components": .bool(true), "executed": .bool(false)]),
                                                 "next": .string(GizmoRenderCheck.applies(manifest) ? GizmoRenderCheck.stagedNext
                                                     : "Preview with gizmos_run (gizmoID and draftID). Then gizmos_activate with this fingerprint, plus expectedActiveRevision from gizmos_inspect if the gizmo already exists; then workspace_apply to place it.")]
            return .object(reply)
        case "gizmos.activate":
            let expected = params["expectedActiveRevision"]?.stringValue
            let result: GizmoLibrarySnapshot
            do {
                result = try library.activate(.init(
                    draftID: try string("draftID", in: params),
                    fingerprint: try string("fingerprint", in: params),
                    expectedActiveRevision: expected
                ))
            } catch GizmoLibraryError.lastPreviewFailed(let draftID, let runID, _) {
                // A failed gizmos_run answered with its error and no run id, so the error is how the agent knows which preview this was.
                let error = platform.runs.runs.last { $0.id == runID }?.error?.split(separator: "\n").first.map { String($0.prefix(200)) }
                throw GizmoLibraryError.lastPreviewFailed(draftID, runID: runID, error: error)
            }
            if let gizmoID = result.items.first?.manifest.id {
                try recordHarnessConsent(try platform.package(gizmoID), sessionID: sessionID)
            }
            var reply = try Self.libraryResponse(result, isPackage: result.items.first.map { item in platform.packages.packages.contains { $0.manifest.id == item.manifest.id } } ?? false).objectValue ?? [:]
            if let manifest = result.items.first?.manifest, library.replacesShipped(manifest.id) {
                onBundledReplaced(manifest, sessionID)
                reply["replacedBundled"] = .bool(true)
                reply["restore"] = .string("\(manifest.id) now replaces a gizmo Gizmate ships, and Settings › Insights says so. gizmos_restore without revision, at the workspace revision and this activeRevision, brings the shipped one back.")
            }
            return .object(reply)
        case "gizmos.delete":
            // Optional here: a gizmo already deleted or only staged has no
            // active revision to pass (inspect reports null) and no placement.
            // The library asks an installed gizmo's delete for both.
            let expectedWorkspaceRevision = (params["expectedWorkspaceRevision"] ?? .null) == .null
                ? nil : try integer("expectedWorkspaceRevision", in: params)
            let result = try library.delete(.init(
                gizmoID: try string("gizmoID", in: params),
                expectedActiveRevision: params["expectedActiveRevision"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 },
                expectedWorkspaceRevision: expectedWorkspaceRevision,
                purge: params["purge"]?.boolValue ?? false
            ))
            return try .init(encoding: result)
        case "gizmos.restore":
            let result = try library.restore(.init(
                gizmoID: try string("gizmoID", in: params),
                revision: params["revision"]?.stringValue,
                expectedWorkspaceRevision: try integer("expectedWorkspaceRevision", in: params),
                expectedActiveRevision: params["expectedActiveRevision"]?.stringValue
            ))
            return try Self.libraryResponse(result, isPackage: result.items.first.map { item in platform.packages.packages.contains { $0.manifest.id == item.manifest.id } } ?? false)
        case "gizmos.open":
            let gizmoID = try string("gizmoID", in: params)
            // An open runs the resident's onMount: a harness's call is its
            // consent, as it is for run and activate.
            if let package = try? platform.package(gizmoID) { try recordHarnessConsent(package, sessionID: sessionID) }
            try library.open(.init(gizmoID: gizmoID))
            return .object(["opened": .bool(true)])
        case "gizmos.close":
            library.close(.init(gizmoID: try string("gizmoID", in: params)))
            return .object(["closed": .bool(true)])
        case "workspace.inspect":
            return try withUnrenderable(library.workspace.snapshot())
        case "workspace.apply":
            guard let raw = params["operations"]?.arrayValue else {
                throw GizmoPlatformError.execution("Supply operations.")
            }
            let operations = try raw.enumerated().map { index, value in
                do { return try parseWorkspaceOperation(value) } catch let error as FieldDecodingError {
                    throw GizmoPlatformError.execution(GizmoDecodingDiagnostic.message(error.error, root: "$.operations[\(index)].\(error.field)")
                        + ". The operation shapes are in workspace_apply's input schema.")
                }
            }
            let before = library.workspace.snapshot()
            let result = try library.applyWorkspace(.init(
                expectedRevision: try integer("expectedRevision", in: params),
                operations: operations
            ))
            var reply = try withUnrenderable(result).objectValue ?? [:]
            let displaced = Self.displaced(from: before, to: result)
            if !displaced.isEmpty { reply["displaced"] = .array(displaced) }
            let unplaced = Self.unplaced(from: before, to: result)
            if !unplaced.isEmpty { reply["unplaced"] = .array(unplaced) }
            return .object(reply)
        case "gizmos.run":
            let gizmoID = try string("gizmoID", in: params)
            let draftID = try optionalDraftID(params)
            if let draftID, !grant.drafts.contains(draftID) {
                guard platform.packages.drafts.contains(where: { $0.id == draftID }) else { throw platform.packages.draftError(draftID) }
                throw GizmoPlatformError.permissionRequired("this draft")
            }
            let inputs = try Self.inputBindings(params["inputs"])
            var scope = GizmoRunScope()
            scope.sessionID = sessionID
            scope.artifactIDs = usableArtifactIDs(grant)
            scope.allowsInlineFiles = true
            scope.headless = true
            let snapshot: GizmoPackageSnapshot
            if let draftID, let draft = platform.packages.drafts.first(where: { $0.id == draftID && $0.manifest.id == gizmoID }) {
                snapshot = .init(manifest: draft.manifest, directory: draft.directory)
            } else { snapshot = try platform.package(gizmoID) }
            let manifest = snapshot.manifest
            // The operation the Ring and a shortcut run, so a preview without
            // operationID tries what the person will get (tester1 round 3).
            let operationID = params["operationID"]?.stringValue ?? manifest.operations.first?.id ?? "run"
            scope.capabilities = try recordHarnessConsent(snapshot, sessionID: sessionID)
            // A preview keeps its own state per session; an installed gizmo has
            // one state per instance, the one its ring or edge surface shows.
            let instanceID = manifest.state.map { _ in
                let name = params["instanceID"]?.stringValue ?? "default"
                return draftID == nil ? GizmoPlatform.installedInstanceID(gizmoID: gizmoID, instanceID: name)
                    : GizmoPlatform.appInstanceID(sessionID: sessionID, gizmoID: gizmoID, instanceID: name, draftID: draftID)
            }
            // An app with no operation is rendered, not run: its preview is
            // what its views show from the state, and for a draft that render
            // is the passing preview (tester1 round 21 N1).
            if GizmoRenderCheck.applies(manifest) {
                try GizmoRenderCheck.validate(manifest)
                let state = try instanceID.map { try platform.states.state(instanceID: $0, definition: manifest.state) }
                if let draftID { try platform.packages.recordPreview(draftID, runID: GizmoRenderCheck.previewID, succeeded: true) }
                var reply: [String: GizmoValueV2] = ["rendered": GizmoRenderCheck.render(manifest, state: state),
                                                     "preview": .string(GizmoRenderCheck.previewNote(draft: draftID != nil))]
                if let state { reply["state"] = try .init(encoding: state) }
                return .object(reply)
            }
            // No itemID: it only keyed a row's request lock, filled no item
            // binding, and nothing said so (tester1 round 10 N4). A row's
            // values arrive as inputs, as the refusal for a missing one says.
            let run = try await platform.run(gizmoID: gizmoID, operationID: operationID, inputs: inputs, scope: scope,
                instanceID: instanceID, draftID: draftID)
            // A background operation's run is still going: there are no
            // outputs to read and no preview verdict yet, so the reply is the
            // run and how to watch it. Waiting here is exactly what config
            // background says not to do.
            if let operation = manifest.operations.first(where: { $0.id == operationID }), GizmoPythonExecutor.isBackground(operation) {
                return .object([
                    "run": try .init(encoding: run),
                    "runID": .string(run.id),
                    "background": .bool(true),
                    "next": .string("This operation is background, so it was started rather than waited for. Call runs_inspect with runID \"\(run.id)\" for its status, how far it says it has got and, once it succeeds, its artifacts; runs_cancel stops it. It ends if Gizmate closes." + (draftID == nil ? "" : " Activation needs a preview that succeeded, so watch this one until its status is succeeded before calling gizmos_activate.")),
                ])
            }
            let produced = try run.outputs.values.map { try platform.artifacts.artifact($0) }
            // Merge grants again after await: a user's attachment may have
            // arrived while the executor was running.
            grant = try permissions(sessionID)
            let created = Set(produced.map(\.id)).union(run.inputs.values.compactMap { $0.artifact?.id })
            grant.artifacts.formUnion(created)
            try save(grant, sessionID: sessionID)
            var reply: [String: GizmoValueV2] = ["run": try .init(encoding: run), "artifacts": try .init(encoding: produced)]
            if let receipts = platform.deliveries[run.id] { reply["deliveries"] = .array(receipts.map(Self.deliveryEntry)) }
            // Which slot and model a prompt ran on, so an agent comparing
            // slots reads it here and not off Ollama (tester1 round 16 N11).
            if let model = platform.promptModels[run.id] { reply["model"] = model.value }
            // An input cut to that model's context, never sent whole and
            // never silently answered from a fragment (tester1 round 19 N1).
            if let warnings = platform.warnings[run.id] { reply["warnings"] = .array(warnings.map(GizmoValueV2.string)) }
            // What a native action with no outputs did, as the Ring confirms
            // it: a preview answered artifacts: [] and nothing else (tester1
            // round 17 N9).
            if let confirmation = platform.confirmations[run.id] { reply["confirmation"] = confirmation }
            // A script's print was readable only when it failed (tester1 round 6 N9).
            if manifest.operation(id: operationID)?.execution.runtime == .python {
                let tail = Self.logTail(platform.logs[run.id] ?? "")
                reply["logs"] = .string(tail.text)
                if tail.cut { reply["logsCut"] = .string("logs is only the last \(Self.logTailBytes / 1024) KB of what the script wrote to stdout and stderr; the part before it was cut.") }
            }
            return .object(reply)
        case "artifacts.list":
            let usable = usableArtifactIDs(grant)
            return try Self.artifactPage(platform.artifacts.artifacts.filter { usable.contains($0.id) }, params: params)
        case "artifacts.read":
            let reference: GizmoArtifactReferenceV2
            if let payload = params["reference"] { reference = try payload.decode(GizmoArtifactReferenceV2.self) }
            else { reference = .init(id: try string("id", in: params)) }
            let artifact = try platform.artifacts.artifact(reference)
            guard usableArtifactIDs(grant).contains(reference.id) else {
                throw GizmoPlatformError.execution("Artifact \(reference.id) was made by another agent's session, and this session was not given it. artifacts_list names the ones this session can use.")
            }
            // The value once: the record carried it too, so a 900 KB artifact
            // came back as 1.8 MB and a path read still sent all of it (tester1 F38).
            var record = try GizmoValueV2(encoding: artifact).objectValue ?? [:]
            record["value"] = nil
            return .object(["artifact": .object(record), "value": try platform.artifacts.value(reference)])
        case "settings.inspect":
            return try requiredSettings().inspectSettings()
        case "settings.apply":
            guard let operations = params["operations"]?.arrayValue else { throw GizmoPlatformError.execution("Supply operations.") }
            return try requiredSettings().applySettings(expectedRevision: try string("expectedRevision", in: params), operations: operations)
        case "state.read", "state.update":
            let gizmoID = try string("gizmoID", in: params)
            let name = params["instanceID"]?.stringValue ?? "default"
            let draftID = try optionalDraftID(params)
            let manifest: GizmoManifestV2
            let instanceID: String
            if let draftID {
                // A draft's state is its previews' state, the instance gizmos_run
                // with this draftID keeps for this session (tester1 round 3 F9).
                guard let draft = platform.packages.drafts.first(where: { $0.id == draftID }) else { throw platform.packages.draftError(draftID) }
                guard draft.manifest.id == gizmoID else {
                    throw GizmoPlatformError.execution("Draft \(draftID) belongs to \(draft.manifest.id). Call \(method == "state.read" ? "state_read" : "state_update") again with gizmoID \(draft.manifest.id).")
                }
                guard grant.drafts.contains(draftID) else { throw GizmoPlatformError.permissionRequired("this draft") }
                manifest = draft.manifest
                instanceID = GizmoPlatform.appInstanceID(sessionID: sessionID, gizmoID: gizmoID, instanceID: name, draftID: draftID)
            } else {
                do { manifest = try platform.package(gizmoID).manifest } catch {
                    let verb = method == "state.read" ? "state_read" : "state_update"
                    // Deleted before drafted: a superseded draft is the least
                    // likely thing an agent asking about this id means (tester1
                    // round 7 N6).
                    let retained = platform.packages.retainedRevisions(for: gizmoID)
                    if let latest = retained.last {
                        throw GizmoPlatformError.execution("\(gizmoID) was deleted. gizmos_restore with revision \"\(latest)\" (retained: \(retained.map { "\"\($0)\"" }.joined(separator: ", "))), at the revision workspace_inspect returns, brings it back with its state; then call \(verb) again.")
                    }
                    guard let draft = platform.packages.drafts.last(where: { $0.manifest.id == gizmoID }) else { throw error }
                    throw GizmoPlatformError.execution("\(gizmoID) is not installed; it is staged as draft \(draft.id). A draft's state is what its previews keep: call \(verb) again with draftID \"\(draft.id)\". Before the first preview it is revision 0 with the default value.")
                }
                instanceID = GizmoPlatform.installedInstanceID(gizmoID: gizmoID, instanceID: name)
            }
            guard let definition = manifest.state else { throw GizmoPlatformError.execution("This gizmo has no state.") }
            var expectedRevision: Int?
            if method == "state.update" {
                guard let revision = params["expectedRevision"]?.numberValue,
                      revision >= 0, let integer = Int(exactly: revision), params["value"] != nil else {
                    throw GizmoPlatformError.execution("State updates require expectedRevision and value.")
                }
                expectedRevision = integer
            }
            // The default instance exists from the first read; a named one
            // exists once something wrote it. A typo used to read back as a
            // fresh empty instance (tester1 F16).
            if draftID == nil, name != "default", !platform.states.exists(instanceID: instanceID), expectedRevision != 0 {
                let existing = platform.states.instanceIDs(prefix: GizmoPlatform.installedInstanceID(gizmoID: gizmoID, instanceID: ""))
                    .compactMap { GizmoPlatform.instanceName($0, gizmoID: gizmoID) }
                let names = (["default"] + existing.filter { $0 != "default" }).map { "\"\($0)\"" }.joined(separator: ", ")
                throw GizmoPlatformError.execution("No state instance \"\(name)\" exists for \(gizmoID). Instances: \(names). Omit instanceID for \"default\", or call state_update with instanceID \"\(name)\" at expectedRevision 0 to create it.")
            }
            guard let expectedRevision, let value = params["value"] else {
                return try .init(encoding: platform.states.state(instanceID: instanceID, definition: definition))
            }
            return try .init(encoding: platform.states.update(instanceID: instanceID, expectedRevision: expectedRevision, value: value, definition: definition))
        default: throw GizmoPlatformError.unsupportedCapability(method)
        }
    }

    /// The workspace, with any gizmo an edge lists and cannot draw named
    /// under unrenderable so an agent can move it.
    private func withUnrenderable(_ workspace: GizmoWorkspaceV1) throws -> GizmoValueV2 {
        var value = try GizmoValueV2(encoding: workspace).objectValue ?? [:]
        let leftovers = library.unrenderable(in: workspace)
        if !leftovers.isEmpty { value["unrenderable"] = try .init(encoding: leftovers) }
        return .object(value)
    }

    /// Every gizmo an apply took off the edges, the dismissal that went with
    /// it, and where it still is. The top edge holds one gizmo, so setEdge top
    /// with a timer took Ask off it and cleared its "pinned" without a word,
    /// and only an inspect kept from before told the agent how to put it back
    /// (tester1 round 6 N7).
    static func displaced(from before: GizmoWorkspaceV1, to after: GizmoWorkspaceV1) -> [GizmoValueV2] {
        let docked = Set(after.edges.allGizmoIDs)
        return GizmoWorkspaceEdge.allCases.flatMap { edge in
            before.edges[edge].filter { !docked.contains($0) }.map { id -> GizmoValueV2 in
                var entry: [String: GizmoValueV2] = ["gizmoID": .string(id), "edge": .string(edge.rawValue), "reachable": .bool(after.places(id))]
                var next = "\(id) left the \(edge.rawValue) edge"
                var putBack = "setEdge \(edge.rawValue) with it"
                if let dismissal = before.edges.dismissalByGizmo[id] {
                    entry["clearedDismissal"] = .string(dismissal.rawValue)
                    next += ", and its dismissal \"\(dismissal.rawValue)\" was cleared with it"
                    putBack += " and setDismissal \(dismissal.rawValue)"
                }
                let slots = ringSlots(of: id, in: after)
                next += slots.isEmpty
                    ? ". It is on no ring slot and no edge now, so nobody can reach it; \(putBack) puts it back, or setRingSlot puts it on the ring."
                    : ". It is still on the ring at " + slots.joined(separator: " and ") + "."
                entry["next"] = .string(next)
                return .object(entry)
            }
        }
    }

    /// Every gizmo the apply took off the ring and left on no slot and no
    /// edge. removeFolder with six gizmos inside answered with the edges it
    /// changed and nothing about the six (tester1 round 8 N9).
    static func unplaced(from before: GizmoWorkspaceV1, to after: GizmoWorkspaceV1) -> [GizmoValueV2] {
        let docked = Set(before.edges.allGizmoIDs)
        var seen: Set<String> = []
        var entries: [GizmoValueV2] = []
        func walk(_ slots: [GizmoWorkspaceRingItem], path: [String]) {
            for (index, item) in slots.enumerated() {
                switch item {
                case .gizmo(let id) where !seen.contains(id) && !docked.contains(id) && !after.places(id):
                    seen.insert(id)
                    let folder = path.last.flatMap { id in before.ring.folders.first { $0.id == id } }
                    let place = folder.map { "slot \(index) of folder \"\($0.name)\" (path \(Self.quoted(path)))" } ?? "root slot \(index)"
                    let gone = folder.map { folder in !after.ring.folders.contains { $0.id == folder.id } } ?? false
                    let putBack = gone ? "setRingSlot puts it in any free slot" : "setRingSlot at path \(Self.quoted(path)) index \(index) puts it back"
                    entries.append(.object([
                        "gizmoID": .string(id), "path": .array(path.map(GizmoValueV2.string)), "index": .number(Double(index)),
                        "next": .string("\(id) was at \(place)\(gone ? ", which this apply removed" : ""). It is on no ring slot and no edge now, so nobody can reach it; \(putBack)."),
                    ]))
                case .folder(let id) where path.count < 2:
                    if let folder = before.ring.folders.first(where: { $0.id == id }) { walk(folder.slots, path: path + [id]) }
                default:
                    continue
                }
            }
        }
        walk(before.ring.slots, path: [])
        return entries
    }

    private static func quoted(_ path: [String]) -> String {
        "[" + path.map { "\"\($0)\"" }.joined(separator: ", ") + "]"
    }

    private static func ringSlots(of id: String, in workspace: GizmoWorkspaceV1) -> [String] {
        workspace.ring.slots.indices.filter { workspace.ring.slots[$0] == .gizmo(id) }.map { "root slot \($0)" }
            + workspace.ring.folders.flatMap { folder in
                folder.slots.indices.filter { folder.slots[$0] == .gizmo(id) }.map { "slot \($0) of folder \"\(folder.name)\" (id \"\(folder.id)\")" }
            }
    }

    /// An empty draftID read as "Draft  is not staged. Activation consumes a
    /// draft…", which sent the reader toward activation (tester1 round 5 N11).
    private func optionalDraftID(_ params: GizmoValueV2) throws -> String? {
        guard let draftID = params["draftID"]?.stringValue else { return nil }
        guard !draftID.isEmpty else {
            throw GizmoPlatformError.execution("draftID is empty. Pass the draftID gizmos_stage returned, or omit draftID for the installed gizmo.")
        }
        return draftID
    }

    private func requiredSettings() throws -> GizmateSettingsBridge {
        guard let settings else { throw GizmoPlatformError.execution("Settings are not available in this process.") }
        return settings
    }

    private func string(_ name: String, in value: GizmoValueV2) throws -> String {
        guard let string = value[name]?.stringValue, !string.isEmpty else { throw GizmoPlatformError.execution("Supply \(name).") }
        return string
    }

    private func integer(_ name: String, in value: GizmoValueV2) throws -> Int {
        guard let number = value[name]?.numberValue,
              number >= 0,
              let integer = Int(exactly: number)
        else { throw GizmoPlatformError.execution("Supply integer \(name).") }
        return integer
    }

    private func requiredLibraryItem(_ snapshot: GizmoLibrarySnapshot) throws -> GizmoLibraryItemSnapshot {
        guard let item = snapshot.items.first else {
            throw GizmoPlatformError.execution("The gizmo is unavailable.")
        }
        return item
    }

    private func parseWorkspaceOperation(_ value: GizmoValueV2) throws -> GizmoWorkspaceOperation {
        let op = try string("op", in: value)
        switch op {
        case "setRingSlot":
            guard let item = value["item"] else { throw GizmoPlatformError.execution("setRingSlot requires item.") }
            return .setRingSlot(
                path: try (value["path"] ?? .array([])).decode([String].self),
                index: try integer("index", in: value),
                // The same codec `upsertFolder`'s slots go through, so the two
                // cannot drift apart again (tester1 N2).
                item: try decoded(GizmoWorkspaceRingItem.self, field: "item", from: item)
            )
        case "upsertFolder":
            guard let folder = value["folder"] else { throw GizmoPlatformError.execution("upsertFolder requires folder.") }
            return .upsertFolder(try decoded(GizmoWorkspaceRingFolder.self, field: "folder", from: folder))
        case "removeFolder":
            return .removeFolder(try string("id", in: value))
        case "setEdge":
            guard let edge = GizmoWorkspaceEdge(rawValue: try string("edge", in: value)),
                  let ids = value["gizmoIDs"]
            else { throw GizmoPlatformError.execution("setEdge requires a valid edge and gizmoIDs.") }
            return .setEdge(edge: edge, gizmoIDs: try decoded([String].self, field: "gizmoIDs", from: ids))
        case "setDismissal":
            let dismissal: GizmoWorkspaceDismissal?
            if let raw = value["dismissal"]?.stringValue {
                guard let parsed = GizmoWorkspaceDismissal(rawValue: raw) else {
                    throw GizmoPlatformError.execution("Invalid dismissal.")
                }
                dismissal = parsed
            } else { dismissal = nil }
            return .setDismissal(gizmoID: try string("gizmoID", in: value), dismissal: dismissal)
        case "setShortcut":
            let shortcut = try optionalDecoded(GizmoWorkspaceShortcut.self, named: "shortcut", in: value)
            return .setShortcut(gizmoID: try string("gizmoID", in: value), shortcut: shortcut)
        case "setOverride":
            let override = try optionalDecoded(GizmoWorkspaceOverride.self, named: "override", in: value)
            return .setOverride(gizmoID: try string("gizmoID", in: value), override: override)
        case "setBundledEnabled":
            guard let enabled = value["enabled"]?.boolValue else {
                throw GizmoPlatformError.execution("setBundledEnabled requires enabled.")
            }
            return .setBundledEnabled(gizmoID: try string("gizmoID", in: value), enabled: enabled)
        default:
            throw GizmoPlatformError.execution("Unsupported workspace operation \(op).")
        }
    }

    private func optionalDecoded<T: Decodable>(
        _ type: T.Type,
        named name: String,
        in value: GizmoValueV2
    ) throws -> T? {
        guard let payload = value[name], payload != .null else { return nil }
        return try decoded(T.self, field: name, from: payload)
    }

    /// A decoding failure that still knows which field of the operation it
    /// was in; the caller that knows the operation's index finishes the path.
    private struct FieldDecodingError: Error {
        let field: String
        let error: DecodingError
    }

    private func decoded<T: Decodable>(_ type: T.Type, field: String, from payload: GizmoValueV2) throws -> T {
        do { return try payload.decode(T.self) } catch let error as DecodingError {
            throw FieldDecodingError(field: field, error: error)
        }
    }

    /// A call that arrives through the MCP session was approved in the
    /// harness's own permission prompt, by a person who could have run the
    /// same code from that harness's shell. Gizmate's card would ask the same
    /// question a second time, so everything the package can ask for is
    /// recorded as approved instead: for this run, and for every later ring
    /// or edge run of these exact bytes. Any other session still gets the
    /// card. Returns what was recorded, for the run's scope.
    @discardableResult
    private func recordHarnessConsent(_ package: GizmoPackageSnapshot, sessionID: String) throws -> Set<String> {
        guard sessionID == MCPSession.sessionID else { return [] }
        let requested = GizmoPlatform.requestedCapabilities(package.manifest)
        try GizmoPackagePermission.approve(requested, for: package, root: platform.root)
        return requested
    }

    /// What a session may list, read and pass to a run: what its own runs
    /// made or it was given, and everything the person's own runs made. The
    /// agent is the person, as for state_read; "what did my reminder say?"
    /// was answered with "Allow this saved result before running this
    /// operation." for a lifecycle run's note (tester1 round 12, N7).
    private func usableArtifactIDs(_ grant: Grants) -> Set<String> {
        let personsRuns = Set(platform.runs.runs.filter { GizmoPlatform.isPersonsSession($0.sessionID) }.map(\.id))
        return grant.artifacts.union(platform.artifacts.artifacts.filter { personsRuns.contains($0.producer.runID) }.map(\.id))
    }

    private func permissions(_ sessionID: String) throws -> Grants {
        if let value = grants[sessionID] { return value }
        let path = grantFile(sessionID)
        let value = FileManager.default.fileExists(atPath: path.path) ? try GizmoDisk.read(Grants.self, from: path) : Grants()
        grants[sessionID] = value
        return value
    }

    private func save(_ value: Grants, sessionID: String) throws {
        try GizmoDisk.write(value, to: grantFile(sessionID))
        grants[sessionID] = value
    }

    private func grantFile(_ sessionID: String) -> URL {
        platform.root.appendingPathComponent("SessionGrants/" + GizmoDisk.key(sessionID) + ".json")
    }
}

extension GizmoHostTools {
    /// tester2 sent `inputs: {source: "some text"}` and got "source: Expected
    /// to decode Dictionary<String, Any> but found a string instead". The
    /// binding shape is the one thing the caller cannot guess, so a bare
    /// value is answered with it.
    static func inputBindings(_ payload: GizmoValueV2?) throws -> [String: GizmoInputBindingV2] {
        guard let payload else { return [:] }
        guard let object = payload.objectValue else {
            throw GizmoPlatformError.execution("inputs must be an object keyed by input name. Call gizmos_run again with inputs: {<name>: {\"kind\":\"inline\",\"value\":<JSON>}}.")
        }
        var bindings: [String: GizmoInputBindingV2] = [:]
        for (name, value) in object {
            guard value.objectValue != nil, value["kind"] != nil else {
                throw GizmoPlatformError.execution("inputs.\(name) must be a binding, not a bare value: {\"kind\":\"inline\",\"value\":<the JSON value>} or {\"kind\":\"artifact\",\"artifact\":{\"id\":<artifact id>}}. Call gizmos_run again with the value wrapped.")
            }
            do { bindings[name] = try value.decode(GizmoInputBindingV2.self) } catch let error as DecodingError {
                throw GizmoPlatformError.execution(GizmoDecodingDiagnostic.message(error, root: "$.inputs.\(name)", definition: "GizmoInputBindingV2")
                    + ". Call gizmos_run again with the binding fixed.")
            }
        }
        return bindings
    }

    nonisolated static let artifactPageSize = 50
    nonisolated static let maximumArtifactPageSize = 200

    /// One page of the session's artifacts, newest first, as summaries. The
    /// values are `artifacts.read`'s: inlined here, one 900 KB artifact made
    /// the whole list 920 KB and unreadable for every later caller (tester1 F35).
    static func artifactPage(_ visible: [GizmoArtifactV2], params: GizmoValueV2) throws -> GizmoValueV2 {
        var selected = visible
        if let gizmoID = params["gizmoID"]?.stringValue { selected = selected.filter { $0.producer.gizmoID == gizmoID } }
        if let runID = params["runID"]?.stringValue { selected = selected.filter { $0.producer.runID == runID } }
        if let name = params["type"]?.stringValue {
            guard let type = GizmoDataTypeV2(rawValue: name) else {
                throw GizmoPlatformError.execution("type \"\(name)\" is not a data type; use one of \(GizmoDataTypeV2.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            selected = selected.filter { $0.type == type }
        }
        let limit = try params["limit"].map { raw in
            guard let integer = raw.numberValue.flatMap({ Int(exactly: $0) }), (1...maximumArtifactPageSize).contains(integer) else {
                throw GizmoPlatformError.execution("limit must be an integer from 1 to \(maximumArtifactPageSize); omit it for \(artifactPageSize).")
            }
            return integer
        } ?? artifactPageSize
        let offset = try params["offset"].map { raw in
            guard let integer = raw.numberValue.flatMap({ Int(exactly: $0) }), integer >= 0 else {
                throw GizmoPlatformError.execution("offset must be an integer of 0 or more.")
            }
            return integer
        } ?? 0
        // Publication order breaks a tie between two artifacts made in the same second.
        let newestFirst = selected.enumerated()
            .sorted { ($0.element.createdAt ?? "", $0.offset) > ($1.element.createdAt ?? "", $1.offset) }
            .map(\.element)
        let page = newestFirst.dropFirst(offset).prefix(limit)
        var result: [String: GizmoValueV2] = [
            "artifacts": .array(page.map(artifactSummary)),
            "total": .number(Double(newestFirst.count)),
        ]
        let shown = min(offset, newestFirst.count) + page.count
        if shown < newestFirst.count {
            result["next"] = .string("\(newestFirst.count - shown) older. Call artifacts_list again with offset \(shown).")
        }
        return .object(result)
    }

    /// Enough to choose an artifact without reading it.
    static func artifactSummary(_ artifact: GizmoArtifactV2) -> GizmoValueV2 {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var value: [String: GizmoValueV2] = [
            "id": .string(artifact.id),
            "revision": .string(artifact.revision),
            "type": .string(artifact.type.rawValue),
            "multiple": .bool(artifact.multiple),
            "status": .string(artifact.status.rawValue),
            "bytes": .number(Double((try? encoder.encode(artifact.value).count) ?? 0)),
            "producer": .object([
                "runID": .string(artifact.producer.runID),
                "gizmoID": .string(artifact.producer.gizmoID),
                "gizmoRevision": .string(artifact.producer.gizmoRevision),
                "outputName": .string(artifact.producer.outputName),
            ]),
            "preview": .string(artifact.value.platformPreview),
        ]
        if let createdAt = artifact.createdAt { value["createdAt"] = .string(createdAt) }
        return .object(value)
    }

    /// The package files inspect returns: each operation's entry, read as
    /// text. The manifest names the entry, so nothing else in the package
    /// is editable through it.
    static func entryFiles(of snapshot: GizmoPackageSnapshot) throws -> GizmoValueV2 {
        var files: [String: GizmoValueV2] = [:]
        for operation in snapshot.manifest.operations {
            if let entry = operation.execution.entry {
                let url = try snapshot.file(entry)
                _ = try GizmoDisk.regularFile(url, within: [snapshot.directory], maximumBytes: 512 * 1024)
                files[entry] = .string(try String(contentsOf: url, encoding: .utf8))
            }
        }
        return .object(files)
    }

    /// Drafts by when they were staged, newest first, whatever order a
    /// relaunch listed them in.
    static func newestFirst(_ drafts: [GizmoStagedPackage]) -> [GizmoStagedPackage] {
        func staged(_ draft: GizmoStagedPackage) -> Date {
            (try? draft.directory.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
        }
        return drafts.sorted { staged($0) > staged($1) }
    }

    /// One draft in inspect's `drafts`: its id, fingerprint and last preview.
    static func draftEntry(_ draft: GizmoStagedPackage) -> GizmoValueV2 {
        var entry: [String: GizmoValueV2] = ["draftID": .string(draft.id), "fingerprint": .string(draft.fingerprint),
                                             "previewPassed": .bool(draft.previewSucceeded)]
        if let runID = draft.previewRunID { entry["previewRunID"] = .string(runID) }
        return .object(entry)
    }

    /// What gizmos_inspect says next of an id that has drafts and nothing
    /// installed: each draft newest first, by when it was staged, with its
    /// fingerprint and its last preview, and the calls that preview, install
    /// and discard it.
    static func stagedOnly(_ gizmoID: String, drafts: [GizmoStagedPackage]) -> String {
        func described(_ draft: GizmoStagedPackage) -> String {
            let preview = draft.previewRunID.map { draft.previewSucceeded ? "whose last preview passed" : "whose last preview failed (run \($0))" }
                ?? "never previewed"
            return "\(draft.id) (fingerprint \(draft.fingerprint), \(preview))"
        }
        let newest = newestFirst(drafts)
        guard newest.count > 1 else {
            let draft = newest[0]
            return "\(gizmoID) is staged and not activated: it is draft \(described(draft)). gizmos_run with draftID \(draft.id) previews it, "
                + "gizmos_activate with that draftID and fingerprint installs it once its latest preview passes, and gizmos_delete with purge true discards it."
        }
        return "\(gizmoID) is staged and not activated: it has \(newest.count) drafts, newest first: \(newest.map(described).joined(separator: "; ")). "
            + "gizmos_run with a draftID previews that draft, gizmos_activate with its draftID and fingerprint installs it once its latest preview passes, "
            + "and gizmos_delete with purge true discards them all."
    }

    /// What left the run besides its artifacts. A preview's clipboard,
    /// speech and notes are real, so the agent is told what each one did,
    /// and told why a replace did not.
    static func deliveryEntry(_ receipt: GizmoDeliveryReceipt) -> GizmoValueV2 {
        var entry = receipt.detail
        entry["delivery"] = .string(receipt.delivery)
        entry["delivered"] = .bool(receipt.delivered)
        if let output = receipt.output { entry["output"] = .string(output) }
        if let reason = receipt.reason { entry["reason"] = .string(reason) }
        return .object(entry)
    }

    nonisolated static let logTailBytes = 4096

    /// The end of a run's logs, at most `logTailBytes` of UTF-8 and never
    /// starting inside a character.
    static func logTail(_ logs: String) -> (text: String, cut: Bool) {
        let bytes = Array(logs.utf8)
        guard bytes.count > logTailBytes else { return (logs, false) }
        var start = bytes.count - logTailBytes
        while start < bytes.count, bytes[start] & 0xC0 == 0x80 { start += 1 }
        return (String(decoding: bytes[start...], as: UTF8.self), true)
    }

    /// An activate or restore result says whether the gizmo can be reached.
    /// Deleting a gizmo empties its slots, so a restored one is installed and
    /// nowhere, and tester2 (finding 2) had no way to know from the reply.
    static func libraryResponse(_ snapshot: GizmoLibrarySnapshot, isPackage: Bool) throws -> GizmoValueV2 {
        var value = try GizmoValueV2(encoding: snapshot).objectValue ?? [:]
        guard let manifest = snapshot.items.first?.manifest else { return .object(value) }
        let gizmoID = manifest.id
        let reachable = reachable(manifest, in: snapshot.workspace, isPackage: isPackage)
        value["reachable"] = .bool(reachable)
        if !reachable, let edge = GizmoWorkspaceEdge.allCases.first(where: { snapshot.workspace.edges[$0].contains(gizmoID) }) {
            value["next"] = .string("\(gizmoID) is a tool on the \(edge.rawValue) edge and on no ring slot. An edge draws only apps, so nobody can reach it. Call workspace_inspect, then workspace_apply at its revision with setEdge \(edge.rawValue) leaving it out and setRingSlot.")
        } else if !reachable {
            value["next"] = .string("\(gizmoID) is installed but on no ring slot and no edge, so nobody can reach it. Call workspace_inspect, then workspace_apply at its revision with setRingSlot or setEdge.")
        }
        return .object(value)
    }

    /// Whether a person can start the gizmo. An installed package on an edge
    /// is a tab only when it is an app; a tool left there from before edges
    /// refused one is drawn nowhere (tester1 round 3 F7, tester2). Legacy
    /// entries keep the edge's own catalog.
    static func reachable(_ manifest: GizmoManifestV2, in workspace: GizmoWorkspaceV1, isPackage: Bool) -> Bool {
        guard isPackage, manifest.experience == .tool else { return workspace.places(manifest.id) }
        return workspace.onRing(manifest.id)
    }

    /// The library at a glance, sized for a harness's context: identity, home
    /// kind, and each operation's runtime and ports. Views, state, lifecycle,
    /// `execution.config` and instructions are `gizmos.inspect`; a legacy
    /// gizmo's `config.definition` alone is 16 KB, and the full manifests
    /// made this list 77 KB, which Claude Code refuses to read.
    /// What a gizmo's secrets look like from outside: the declared names in
    /// the manifest's order and whether each has a value. Never a value, and
    /// never a length or a prefix either, since both are something to guess
    /// from.
    /// One run as runs_inspect reports it: what it is, where it got to, and
    /// whether anything is still working on it. A run the store calls running
    /// that no task is behind was interrupted by a restart, and saying
    /// "running" then would be a lie the caller waits on forever.
    static func runEntry(_ run: GizmoRunV2, platform: GizmoPlatform) throws -> [String: GizmoValueV2] {
        var entry: [String: GizmoValueV2] = ["run": try .init(encoding: run), "runID": .string(run.id),
                                             "status": .string(run.status.rawValue), "live": .bool(platform.isRunning(run.id))]
        if let progress = platform.progress(of: run.id) { entry["progress"] = progress }
        if let error = run.error { entry["error"] = .string(error) }
        return entry
    }

    static func secretsEntry(_ manifest: GizmoManifestV2, store: GizmoSecretStore) -> GizmoValueV2 {
        .array(store.declared(manifest).map { .object(["name": .string($0.name), "set": .bool($0.isSet)]) })
    }

    static func unavailableEntry(_ stranded: GizmoUnavailablePackage, reachable: Bool, workspaceRevision: Int) -> GizmoValueV2 {
        .object([
            "id": .string(stranded.id), "name": .string(stranded.name), "activeRevision": .string(stranded.revision),
            "unavailable": .string(stranded.reason), "enabled": .bool(false), "reachable": .bool(reachable),
            "workspaceRevision": .number(Double(workspaceRevision)),
            "next": .string("Nothing but gizmos_delete acts on \(stranded.id): call it with expectedActiveRevision \"\(stranded.revision)\" and expectedWorkspaceRevision \(workspaceRevision)."),
        ])
    }

    /// The wire form of a moment, the one run and artifact records use.
    static func timestamp(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    static func listEntry(_ manifest: GizmoManifestV2, reachable: Bool, enabled: Bool) -> GizmoValueV2 {
        // Enough to call the operation without inspecting: a default makes an
        // input optional in practice, and the label is what the user sees (N10).
        func port(_ port: GizmoPortV2) -> GizmoValueV2 {
            var value: [String: GizmoValueV2] = ["name": .string(port.name), "type": .string(port.type.rawValue),
                                                 "required": .bool(port.required && port.defaultValue == nil)]
            if let label = port.label { value["label"] = .string(label) }
            if let defaultValue = port.defaultValue { value["defaultValue"] = defaultValue }
            if port.multiple { value["multiple"] = .bool(true) }
            if !port.acquisition.isEmpty { value["acquisition"] = .array(port.acquisition.map(GizmoValueV2.string)) }
            // What the gizmo does with a value, beyond returning it (tester1 round 5 N5).
            if let delivery = port.delivery { value["delivery"] = .string(delivery.rawValue) }
            if port.retain { value["retain"] = .bool(true) }
            return .object(value)
        }
        let operations = manifest.operations.map { operation -> GizmoValueV2 in
            var value: [String: GizmoValueV2] = [
                "id": .string(operation.id),
                "runtime": .string(operation.execution.runtime.rawValue),
                "inputs": .array(operation.inputs.map(port)),
                "outputs": .array(operation.outputs.map(port)),
            ]
            if let name = operation.name { value["name"] = .string(name) }
            if !operation.summary.isEmpty { value["summary"] = .string(operation.summary) }
            if let capability = operation.execution.capability { value["capability"] = .string(capability) }
            return .object(value)
        }
        var value: [String: GizmoValueV2] = [
            "id": .string(manifest.id),
            "name": .string(manifest.name),
            "summary": .string(manifest.summary),
            "origin": .string(manifest.origin.rawValue),
            "experience": .string(manifest.experience.rawValue),
            "revision": .string(manifest.revision),
            "operations": .array(operations),
            "enabled": .bool(enabled),
            "reachable": .bool(reachable),
        ]
        if let icon = manifest.icon { value["icon"] = .string(icon) }
        // When an app runs by itself: on every copy, on a timer while shown.
        if let lifecycle = manifest.lifecycle, let encoded = try? GizmoValueV2(encoding: lifecycle) { value["lifecycle"] = encoded }
        return .object(value)
    }
}
