import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// Deletion keeps revisions so a person can undo; it was never an archive.
/// One day of testing left 160 deleted gizmos, 104 KB of gizmos_list with
/// includeDeleted, and every round added more. A tombstone now expires seven
/// days after the delete, and the launch sweep purges it with whatever only
/// it referenced.
@MainActor
final class GizmoTombstoneExpiryTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var library: GizmoLibraryService!
    private var host: GizmoHostTools!
    private let week: TimeInterval = 7 * 24 * 60 * 60

    override func setUpWithError() throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("tombstones-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory)
        library = GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory))
        host = GizmoHostTools(platform: platform, library: library)
    }

    override func tearDown() { if let directory { try? FileManager.default.removeItem(at: directory) } }

    private func manifest(_ id: String, revision: String = "1") -> GizmoManifestV2 {
        .init(id: id, revision: revision, name: id, origin: .user, experience: .app,
              operations: [.init(id: "run", outputs: [.init(name: "result", type: .text)], execution: .init(runtime: .prompt, instruction: "Run"))],
              views: [.init(id: "v", component: "text")])
    }

    @discardableResult
    private func install(_ id: String, revision: String = "1") throws -> GizmoPackageSnapshot {
        let draft = try platform.packages.stage(manifest(id, revision: revision), files: ["notes.txt": Data(revision.utf8)])
        return try platform.packages.save(draft.id)
    }

    private func packageDirectory(_ id: String) -> URL {
        directory.appendingPathComponent("Packages").appendingPathComponent(GizmoDisk.key(id))
    }

    private func deleteThroughHost(_ id: String, purge: Bool = false) async throws {
        let inspected = try await host.handle("gizmos.inspect", params: .object(["gizmoID": .string(id)]), sessionID: "mcp")
        var params: [String: GizmoValueV2] = [
            "gizmoID": .string(id),
            "expectedActiveRevision": inspected["activeRevision"] ?? .null,
            "expectedWorkspaceRevision": inspected["workspaceRevision"] ?? .number(0),
        ]
        if purge { params["purge"] = .bool(true) }
        _ = try await host.handle("gizmos.delete", params: .object(params), sessionID: "mcp")
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func testADeleteStampsTheTombstoneAndARestoreClearsIt() throws {
        try install("user.gone")
        XCTAssertNil(platform.packages.deletedAt(for: "user.gone"), "an installed gizmo has no delete date")

        let before = Date()
        try platform.packages.delete("user.gone")
        let deletedAt = try XCTUnwrap(platform.packages.deletedAt(for: "user.gone"))
        XCTAssertGreaterThanOrEqual(deletedAt.timeIntervalSince1970 + 1, before.timeIntervalSince1970)
        XCTAssertLessThanOrEqual(deletedAt.timeIntervalSinceNow, 1)
        XCTAssertEqual(try XCTUnwrap(platform.packages.expiry(for: "user.gone")).timeIntervalSince(deletedAt), week, accuracy: 0.001)
        XCTAssertTrue(exists(packageDirectory("user.gone").appendingPathComponent("deleted.json")), "the record is a file a person can read")

        _ = try platform.packages.activateRetained(id: "user.gone", revision: "1")
        XCTAssertNil(platform.packages.deletedAt(for: "user.gone"), "a restored gizmo is no tombstone")
        XCTAssertFalse(exists(packageDirectory("user.gone").appendingPathComponent("deleted.json")))

        // A new revision saved over a tombstone is a restore too.
        try platform.packages.delete("user.gone")
        try install("user.gone", revision: "2")
        XCTAssertNil(platform.packages.deletedAt(for: "user.gone"))
    }

    /// The 160 tombstones of 2026-09-17 were made before the record existed.
    /// Removing active.json touched the package directory, so its date is the
    /// delete, and they expire a week after the day they were made.
    func testATombstoneWithoutARecordExpiresFromItsDirectoryDate() throws {
        try install("user.old")
        try platform.packages.delete("user.old")
        try FileManager.default.removeItem(at: packageDirectory("user.old").appendingPathComponent("deleted.json"))
        let eightDaysAgo = Date(timeIntervalSinceNow: -8 * 24 * 60 * 60)
        try FileManager.default.setAttributes([.modificationDate: eightDaysAgo], ofItemAtPath: packageDirectory("user.old").path)

        XCTAssertEqual(try XCTUnwrap(platform.packages.deletedAt(for: "user.old")).timeIntervalSince1970, eightDaysAgo.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(library.purgeExpired(), ["user.old"])
        XCTAssertFalse(exists(packageDirectory("user.old")))
        XCTAssertEqual(platform.packages.deletedIDs(), [])
    }

    func testTheSweepPurgesExpiredTombstonesAndWhatOnlyTheyReferenced() async throws {
        let expired = try install("user.expired")
        let fresh = try install("user.fresh")
        try install("user.live")
        let expiredApproval = try GizmoPackagePermission.file(expired, root: directory)
        let freshApproval = try GizmoPackagePermission.file(fresh, root: directory)
        try GizmoPackagePermission.approve(["network.http"], for: expired, root: directory)
        try GizmoPackagePermission.approve(["network.http"], for: fresh, root: directory)

        // State of the expired gizmo's instance and of a draft preview of it.
        _ = try platform.states.state(instanceID: GizmoPlatform.installedInstanceID(gizmoID: "user.expired"))
        _ = try platform.states.state(instanceID: GizmoPlatform.appInstanceID(sessionID: "mcp", gizmoID: "user.expired", draftID: "d1"))
        _ = try platform.states.state(instanceID: GizmoPlatform.installedInstanceID(gizmoID: "user.live"))

        // Three artifacts of the expired gizmo: one a live gizmo's run took
        // as input, one a live gizmo's artifact was derived from, one nothing
        // references. And a run record for each of its runs.
        func producer(_ id: String, run: String) -> GizmoArtifactProducerV2 { .init(runID: run, gizmoID: id, gizmoRevision: "1", outputName: "result") }
        let taken = try platform.artifacts.publish(type: .text, value: .string("taken"), producer: producer("user.expired", run: "r1"))
        let source = try platform.artifacts.publish(type: .text, value: .string("source"), producer: producer("user.expired", run: "r1"))
        let orphan = try platform.artifacts.publish(type: .text, value: .string("orphan"), producer: producer("user.expired", run: "r2"))
        let derived = try platform.artifacts.publish(type: .text, value: .string("derived"), producer: producer("user.live", run: "r3"),
                                                    derivedFrom: [.init(id: source.id, revision: source.revision)])
        try platform.runs.put(.init(id: "r1", gizmoID: "user.expired", gizmoRevision: "1", operationID: "run", status: .succeeded,
                                    outputs: ["result": .init(id: taken.id, revision: taken.revision)]))
        try platform.runs.put(.init(id: "r2", gizmoID: "user.expired", gizmoRevision: "1", operationID: "run", status: .succeeded,
                                    outputs: ["result": .init(id: orphan.id, revision: orphan.revision)]))
        try platform.runs.put(.init(id: "r3", gizmoID: "user.live", gizmoRevision: "1", operationID: "run", status: .succeeded,
                                    inputs: ["source": .init(kind: .artifact, artifact: .init(id: taken.id, revision: taken.revision))]))
        let inputs = try GizmoDisk.ensure(platform.inputsDirectory(runID: "r1"))

        // Placed, then deleted through the host so the placement is remembered.
        _ = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(0), "operations": .array([
            .object(["op": .string("setEdge"), "edge": .string("left"), "gizmoIDs": .array([.string("user.expired"), .string("user.fresh")])]),
        ])]), sessionID: "mcp")
        try await deleteThroughHost("user.expired")
        try await deleteThroughHost("user.fresh")
        let placements = directory.appendingPathComponent("Workspace/RemovedPlacements")
        XCTAssertTrue(exists(placements.appendingPathComponent(GizmoDisk.key("user.expired") + ".json")))
        // Eight days ago, as the record says.
        let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSinceNow: -8 * 24 * 60 * 60))
        try Data("{\"deletedAt\": \"\(stamp)\"}".utf8).write(to: packageDirectory("user.expired").appendingPathComponent("deleted.json"))

        XCTAssertEqual(library.purgeExpired(), ["user.expired"])

        XCTAssertFalse(exists(packageDirectory("user.expired")), "revisions and the record")
        XCTAssertFalse(exists(expiredApproval), "the approval of those exact bytes")
        XCTAssertFalse(exists(placements.appendingPathComponent(GizmoDisk.key("user.expired") + ".json")), "where it lived")
        XCTAssertFalse(exists(inputs), "a run's kept input files")
        XCTAssertEqual(platform.runs.runs.map(\.id), ["r3"], "its run records")
        XCTAssertEqual(Set(platform.artifacts.artifacts.map(\.id)), [taken.id, source.id, derived.id], "what a kept run took or a kept artifact came from stays; the orphan goes")
        XCTAssertTrue(exists(platform.artifacts.directory.appendingPathComponent(GizmoDisk.key(taken.id))))
        XCTAssertFalse(exists(platform.artifacts.directory.appendingPathComponent(GizmoDisk.key(orphan.id))))
        XCTAssertEqual(platform.states.instanceIDs(prefix: ""), [GizmoPlatform.installedInstanceID(gizmoID: "user.live")], "its state, previews included")

        XCTAssertEqual(platform.packages.deletedIDs(), ["user.fresh"], "a tombstone within its week stays")
        XCTAssertTrue(exists(freshApproval))
        XCTAssertTrue(exists(packageDirectory("user.fresh")))
        XCTAssertEqual(try platform.packages.package("user.live").manifest.id, "user.live")
        XCTAssertEqual(library.purgeExpired(), [], "and the next sweep finds nothing")
    }

    func testAnInstalledGizmoCannotBePurged() throws {
        try install("user.live")
        XCTAssertThrowsError(try platform.packages.purge("user.live"))
        XCTAssertEqual(try platform.packages.package("user.live").manifest.revision, "1")
    }

    /// The eval's cleanup, and any agent that knows it will never restore.
    func testADeleteWithPurgeLeavesNothingToRestore() async throws {
        let gone = try install("user.gone")
        let approval = try GizmoPackagePermission.file(gone, root: directory)
        try GizmoPackagePermission.approve(["network.http"], for: gone, root: directory)
        _ = try platform.states.state(instanceID: GizmoPlatform.installedInstanceID(gizmoID: "user.gone"))
        _ = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(0), "operations": .array([
            .object(["op": .string("setEdge"), "edge": .string("left"), "gizmoIDs": .array([.string("user.gone")])]),
        ])]), sessionID: "mcp")

        try await deleteThroughHost("user.gone", purge: true)

        XCTAssertFalse(exists(packageDirectory("user.gone")))
        XCTAssertFalse(exists(approval))
        XCTAssertFalse(exists(directory.appendingPathComponent("Workspace/RemovedPlacements").appendingPathComponent(GizmoDisk.key("user.gone") + ".json")))
        XCTAssertEqual(platform.states.instanceIDs(prefix: ""), [])
        XCTAssertEqual(platform.packages.deletedIDs(), [])
        let listed = try await host.handle("gizmos.list", params: .object(["includeDeleted": .bool(true)]), sessionID: "mcp")
        XCTAssertEqual(listed["gizmos"]?.arrayValue?.count, 0, "no tombstone to list")
        XCTAssertNil(listed["deletedOmitted"])
        do {
            _ = try await host.handle("gizmos.restore", params: .object(["gizmoID": .string("user.gone"), "revision": .string("1"), "expectedWorkspaceRevision": .number(2)]), sessionID: "mcp")
            XCTFail("nothing to restore")
        } catch let error as GizmoPlatformError {
            XCTAssertEqual(error, .missingPackage("user.gone"))
        }
        XCTAssertEqual(library.workspace.snapshot().edges.left, [], "the delete itself stands")

        // Without purge, the same delete keeps the week.
        try install("user.kept")
        try await deleteThroughHost("user.kept")
        XCTAssertEqual(platform.packages.deletedIDs(), ["user.kept"])
    }

    private func refusal(_ method: String, _ params: [String: GizmoValueV2]) async -> String {
        do {
            _ = try await host.handle(method, params: .object(params), sessionID: "mcp")
            return "no error"
        } catch { return MCPSession.errorText(error) }
    }

    /// A run of `id` with one artifact, and the state of one draft preview.
    private func leaveTraces(of id: String, run: String, draftID: String) throws -> GizmoArtifactV2 {
        let artifact = try platform.artifacts.publish(type: .text, value: .string("copied secret"),
                                                     producer: .init(runID: run, gizmoID: id, gizmoRevision: "1", outputName: "result"))
        try platform.runs.put(.init(id: run, gizmoID: id, gizmoRevision: "1", operationID: "run", status: .succeeded,
                                    outputs: ["result": .init(id: artifact.id, revision: artifact.revision)]))
        _ = try platform.states.state(instanceID: GizmoPlatform.appInstanceID(sessionID: "mcp", gizmoID: id, draftID: draftID))
        return artifact
    }

    /// tester1 round 13 N2: purge on a tombstone asked for an active revision
    /// it does not have, then said the gizmo inspect had just found did not
    /// exist. "Forget that clipboard logger and everything it kept" had no call.
    func testPurgeOfADeletedGizmoTakesItsIDAlone() async throws {
        let gone = try install("user.gone")
        let approval = try GizmoPackagePermission.file(gone, root: directory)
        try GizmoPackagePermission.approve(["network.http"], for: gone, root: directory)
        let artifact = try leaveTraces(of: "user.gone", run: "r1", draftID: "d1")
        try await deleteThroughHost("user.gone")
        let expiry = ISO8601DateFormatter().string(from: try XCTUnwrap(platform.packages.expiry(for: "user.gone")))

        let kept = await refusal("gizmos.delete", ["gizmoID": .string("user.gone"), "expectedActiveRevision": .null, "expectedWorkspaceRevision": .number(0)])
        XCTAssertEqual(kept, "user.gone is not installed, so there is nothing to delete; it holds revision \"1\" until \(expiry). Call gizmos_delete with purge true to remove it now, with every run, artifact and state of user.gone, or gizmos_restore to bring the gizmo back.")
        let stale = await refusal("gizmos.delete", ["gizmoID": .string("user.gone"), "expectedActiveRevision": .string("1"), "purge": .bool(true)])
        XCTAssertEqual(stale, "The gizmo is not installed; omit expectedActiveRevision.", "a retained revision is not an active one")
        XCTAssertEqual(platform.packages.deletedIDs(), ["user.gone"], "refusals remove nothing")

        // What inspect reports for a tombstone, passed straight back.
        _ = try await host.handle("gizmos.delete", params: .object(["gizmoID": .string("user.gone"), "expectedActiveRevision": .string(""), "purge": .bool(true)]), sessionID: "mcp")

        XCTAssertFalse(exists(packageDirectory("user.gone")))
        XCTAssertFalse(exists(approval))
        XCTAssertEqual(platform.packages.deletedIDs(), [])
        XCTAssertEqual(platform.runs.runs.map(\.id), [])
        XCTAssertNil(platform.artifacts.artifacts.first { $0.id == artifact.id })
        XCTAssertEqual(platform.states.instanceIDs(prefix: ""), [])
        let again = await refusal("gizmos.delete", ["gizmoID": .string("user.gone"), "purge": .bool(true)])
        XCTAssertEqual(again, "No gizmo user.gone exists. gizmos_list names the installed ones.", "now it really is gone")
    }

    /// The same wall for a gizmo that was only staged: fourteen preview runs
    /// and their artifacts, and nothing over MCP removed them.
    func testPurgeOfAGizmoNeverActivatedDiscardsItsDraftsAndPreviews() async throws {
        let first = try platform.packages.stage(manifest("user.draft"), files: ["notes.txt": Data("a".utf8)])
        let second = try platform.packages.stage(manifest("user.draft"), files: ["notes.txt": Data("b".utf8)])
        let other = try platform.packages.stage(manifest("user.other"), files: [:])
        let draftApproval = try GizmoPackagePermission.file(.init(manifest: first.manifest, directory: first.directory), root: directory)
        try GizmoPackagePermission.approve(["network.http"], for: .init(manifest: first.manifest, directory: first.directory), root: directory)
        let artifact = try leaveTraces(of: "user.draft", run: "r1", draftID: first.id)
        let othersArtifact = try leaveTraces(of: "user.other", run: "r2", draftID: other.id)

        let kept = await refusal("gizmos.delete", ["gizmoID": .string("user.draft")])
        XCTAssertEqual(kept, "user.draft is not installed, so there is nothing to delete; it holds 2 drafts never activated. Call gizmos_delete with purge true to remove them now, with every run, artifact and state of user.draft.")
        XCTAssertEqual(platform.packages.stagedDrafts(for: "user.draft").count, 2)

        let purged = try await host.handle("gizmos.delete", params: .object(["gizmoID": .string("user.draft"), "purge": .bool(true)]), sessionID: "mcp")
        XCTAssertEqual(purged["items"], .array([]))

        XCTAssertEqual(platform.packages.drafts.map(\.id), [other.id], "another gizmo's draft stays")
        XCTAssertFalse(exists(first.directory))
        XCTAssertFalse(exists(second.directory))
        XCTAssertFalse(exists(draftApproval))
        XCTAssertEqual(platform.runs.runs.map(\.id), ["r2"])
        XCTAssertEqual(platform.artifacts.artifacts.map(\.id), [othersArtifact.id])
        XCTAssertNotEqual(artifact.id, othersArtifact.id)
        XCTAssertEqual(platform.states.instanceIDs(prefix: ""), [GizmoPlatform.appInstanceID(sessionID: "mcp", gizmoID: "user.other", draftID: other.id)])
        XCTAssertEqual(GizmoPackageStore(root: directory).drafts.map(\.id), [other.id], "and a relaunch finds none of them")
    }

    /// tester1 rounds 14 and 20, N2: inspect on a gizmo that was only staged
    /// said "No gizmo … exists", and the agent that staged it staged it again.
    /// Round 21: it then refused with the drafts named and no manifest, so a
    /// later session still could not read back what was staged. It answers
    /// like any inspect: the newest draft's manifest and files, its draftID
    /// and fingerprint, every draft, and the calls for them.
    func testInspectOfAGizmoOnlyStagedAnswersWithItsNewestDraft() async throws {
        var python = manifest("user.draft")
        python.operations[0].execution = .init(runtime: .python, entry: "main.py")
        let first = try platform.packages.stage(python, files: ["main.py": Data("print('a')".utf8)])
        let alone = try await host.handle("gizmos.inspect", params: .object(["gizmoID": .string("user.draft")]), sessionID: "mcp")
        XCTAssertEqual(alone["staged"], .bool(true))
        XCTAssertEqual(alone["draftID"], .string(first.id))
        XCTAssertEqual(alone["fingerprint"], .string(first.fingerprint))
        XCTAssertEqual(alone["manifest"], try .init(encoding: python))
        XCTAssertEqual(alone["files"], .object(["main.py": .string("print('a')")]))
        XCTAssertEqual(alone["activeRevision"], .null)
        XCTAssertEqual(alone["availableRevisions"], .array([]))
        XCTAssertEqual(alone["drafts"], .array([.object(["draftID": .string(first.id), "fingerprint": .string(first.fingerprint), "previewPassed": .bool(false)])]))
        XCTAssertEqual(alone["next"], .string("user.draft is staged and not activated: it is draft \(first.id) (fingerprint \(first.fingerprint), never previewed). "
            + "gizmos_run with draftID \(first.id) previews it, gizmos_activate with that draftID and fingerprint installs it once its latest preview passes, "
            + "and gizmos_delete with purge true discards it."))

        // Newest first, whatever order a relaunch lists the drafts in.
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: first.directory.path)
        try platform.packages.recordPreview(first.id, runID: "RUN-1", succeeded: false)
        let second = try platform.packages.stage(python, files: ["main.py": Data("print('b')".utf8)])
        try platform.packages.recordPreview(second.id, runID: "RUN-2", succeeded: true)
        let both = try await host.handle("gizmos.inspect", params: .object(["gizmoID": .string("user.draft")]), sessionID: "mcp")
        XCTAssertEqual(both["draftID"], .string(second.id), "the newest draft is the one inspected")
        XCTAssertEqual(both["files"], .object(["main.py": .string("print('b')")]))
        XCTAssertEqual(both["drafts"], .array([
            .object(["draftID": .string(second.id), "fingerprint": .string(second.fingerprint), "previewPassed": .bool(true), "previewRunID": .string("RUN-2")]),
            .object(["draftID": .string(first.id), "fingerprint": .string(first.fingerprint), "previewPassed": .bool(false), "previewRunID": .string("RUN-1")]),
        ]))
        XCTAssertEqual(both["next"], .string("user.draft is staged and not activated: it has 2 drafts, newest first: "
            + "\(second.id) (fingerprint \(second.fingerprint), whose last preview passed); \(first.id) (fingerprint \(first.fingerprint), whose last preview failed (run RUN-1)). "
            + "gizmos_run with a draftID previews that draft, gizmos_activate with its draftID and fingerprint installs it once its latest preview passes, "
            + "and gizmos_delete with purge true discards them all."))

        // A draft beside an installed revision is inspected as the installed gizmo.
        try install("user.live")
        _ = try platform.packages.stage(manifest("user.live", revision: "2"), files: [:])
        let live = try await host.handle("gizmos.inspect", params: .object(["gizmoID": .string("user.live")]), sessionID: "mcp")
        XCTAssertEqual(live["activeRevision"], .string("1"))
        let nothing = await refusal("gizmos.inspect", ["gizmoID": .string("user.nothing")])
        XCTAssertEqual(nothing, "No gizmo user.nothing exists. gizmos_list names the installed ones.")
    }

    /// tester1 rounds 14 and 20, N2: a purge of a gizmo only staged, at
    /// workspace revision 1 against 625, went through without a word.
    func testAPurgeOfAGizmoNotInstalledRefusesAStaleWorkspaceRevision() async throws {
        let draft = try platform.packages.stage(manifest("user.draft"), files: [:])
        try install("user.gone")
        try await deleteThroughHost("user.gone")
        let actual = library.workspace.snapshot().revision
        for id in ["user.draft", "user.gone"] {
            let stale = await refusal("gizmos.delete", ["gizmoID": .string(id), "expectedWorkspaceRevision": .number(Double(actual + 624)), "purge": .bool(true)])
            XCTAssertEqual(stale, "The workspace is at revision \(actual), not \(actual + 624). Call workspace_inspect and retry with its revision as expectedWorkspaceRevision.")
        }
        XCTAssertEqual(platform.packages.drafts.map(\.id), [draft.id], "a refused purge removes nothing")
        XCTAssertEqual(platform.packages.deletedIDs(), ["user.gone"])

        // The current revision, or none, purges.
        _ = try await host.handle("gizmos.delete", params: .object(["gizmoID": .string("user.draft"), "expectedWorkspaceRevision": .number(Double(actual)), "purge": .bool(true)]), sessionID: "mcp")
        _ = try await host.handle("gizmos.delete", params: .object(["gizmoID": .string("user.gone"), "purge": .bool(true)]), sessionID: "mcp")
        XCTAssertEqual(platform.packages.drafts.map(\.id), [])
        XCTAssertEqual(platform.packages.deletedIDs(), [])
    }

    /// Only a delete that changes something takes the revisions, and an
    /// installed gizmo's delete that leaves one out says which it needs.
    func testAnInstalledGizmoStillNeedsBothRevisions() async throws {
        try install("user.live")
        let noActive = await refusal("gizmos.delete", ["gizmoID": .string("user.live"), "expectedWorkspaceRevision": .number(0), "purge": .bool(true)])
        XCTAssertEqual(noActive, "user.live is installed at active revision \"1\"; pass expectedActiveRevision \"1\" to delete it.")
        let noWorkspace = await refusal("gizmos.delete", ["gizmoID": .string("user.live"), "expectedActiveRevision": .string("1"), "purge": .bool(true)])
        XCTAssertEqual(noWorkspace, "Supply expectedWorkspaceRevision: deleting user.live takes it off the ring and the edges. Call workspace_inspect and pass its revision.")
        let stale = await refusal("gizmos.delete", ["gizmoID": .string("user.live"), "expectedActiveRevision": .string("1"), "expectedWorkspaceRevision": .number(4)])
        XCTAssertTrue(stale.contains("Call workspace_inspect and retry with its revision as expectedWorkspaceRevision."), stale)
        XCTAssertEqual(try platform.packages.package("user.live").manifest.revision, "1", "still installed")
    }

    /// A bundled gizmo is disabled, never purged: what shipped is the app's.
    func testPurgeOnABundledGizmoOnlyDisablesIt() async throws {
        var shipped = manifest("bundled.explain")
        shipped.origin = .bundled
        _ = try platform.packages.save(try platform.packages.stage(shipped, files: [:]).id)

        try await deleteThroughHost("bundled.explain", purge: true)

        XCTAssertEqual(try platform.packages.package("bundled.explain").manifest.revision, "1", "still installed")
        XCTAssertTrue(library.workspace.snapshot().disabledBundledGizmos.contains("bundled.explain"))
        XCTAssertEqual(platform.packages.retainedRevisions(for: "bundled.explain"), ["1"])
    }

    func testTheListAndInspectSayWhenATombstoneExpires() async throws {
        try install("user.gone")
        try await deleteThroughHost("user.gone")
        let expiry = try XCTUnwrap(platform.packages.expiry(for: "user.gone"))
        let expected = ISO8601DateFormatter().string(from: expiry)

        let listed = try await host.handle("gizmos.list", params: .object(["includeDeleted": .bool(true)]), sessionID: "mcp")
        let entry = try XCTUnwrap(listed["gizmos"]?.arrayValue?.first { $0["id"] == .string("user.gone") })
        XCTAssertEqual(entry["deleted"], .bool(true))
        XCTAssertEqual(entry["expiresAt"], .string(expected))

        let inspected = try await host.handle("gizmos.inspect", params: .object(["gizmoID": .string("user.gone")]), sessionID: "mcp")
        XCTAssertEqual(inspected["deleted"], .bool(true))
        XCTAssertEqual(inspected["expiresAt"], .string(expected))
        XCTAssertEqual(inspected["next"], .string("user.gone is deleted, and its revisions are kept until \(expected). Call gizmos_restore with one of availableRevisions at workspaceRevision to bring it back before then."))

        let installed = try await host.handle("gizmos.list", params: .object([:]), sessionID: "mcp")
        XCTAssertNil(installed["gizmos"]?.arrayValue?.first { $0["expiresAt"] != nil }, "an installed gizmo expires never")
    }
}
