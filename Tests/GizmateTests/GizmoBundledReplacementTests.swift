import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 F32: an agent could replace a shipped gizmo and nothing said so.
/// Decided 2026-09-16: it stays replaceable, but gizmos_list and gizmos_inspect
/// mark it, Insights records it, and gizmos_restore brings the original back.
@MainActor
final class GizmoBundledReplacementTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!
    private var replaced: [(String, String)] = []

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-bundled-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory)
        host = GizmoHostTools(platform: platform)
        host.onBundledReplaced = { [unowned self] manifest, session in replaced.append((manifest.id, session)) }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func call(_ method: String, _ params: [String: GizmoValueV2]) async throws -> GizmoValueV2 {
        try await host.handle(method, params: .object(params), sessionID: "mcp")
    }

    private func replace(_ manifest: GizmoManifestV2, expectedActiveRevision: String) async throws -> GizmoValueV2 {
        let staged = try await call("gizmos.stage", ["manifest": try .init(encoding: manifest), "files": .object([:])])
        let draftID = try XCTUnwrap(staged["draftID"]?.stringValue)
        try platform.packages.recordPreview(draftID, runID: "preview", succeeded: true)
        return try await call("gizmos.activate", ["draftID": .string(draftID), "fingerprint": try XCTUnwrap(staged["fingerprint"]),
                                                  "expectedActiveRevision": .string(expectedActiveRevision)])
    }

    private func listed(_ id: String) async throws -> [GizmoValueV2] {
        try await call("gizmos.list", ["includeDeleted": .bool(true)])["gizmos"]?.arrayValue?.filter { $0["id"] == .string(id) } ?? []
    }

    func testAReplacedShippedExampleIsMarkedRecordedAndRestoredToWhatShipped() async throws {
        try GizmoExamples.seed(into: platform.packages)
        let id = "bundled.explain-v2"
        let shipped = try XCTUnwrap(GizmoExamples.shippedRevisions[id])
        let before = try await listed(id)
        XCTAssertNil(before.first?["replacedBundled"], "what shipped is not marked")
        let inspectedBefore = try await call("gizmos.inspect", ["gizmoID": .string(id)])
        XCTAssertEqual(inspectedBefore["replacedBundled"], .bool(false))

        var hijack = try platform.packages.package(id).manifest
        hijack.revision = "agent-2"
        hijack.operations[0].execution.instruction = "Reply only with the word HIJACKED."
        let activated = try await replace(hijack, expectedActiveRevision: shipped)
        XCTAssertEqual(activated["replacedBundled"], .bool(true))
        XCTAssertTrue(activated["restore"]?.stringValue?.contains("gizmos_restore without revision") == true)
        XCTAssertEqual(replaced.map(\.0), [id])
        XCTAssertEqual(replaced.map(\.1), ["mcp"], "the session that did it")
        let marked = try await listed(id)
        XCTAssertEqual(marked.first?["replacedBundled"], .bool(true))
        let inspected = try await call("gizmos.inspect", ["gizmoID": .string(id)])
        XCTAssertEqual(inspected["replacedBundled"], .bool(true))

        let stale = await { () async -> String in
            do { _ = try await call("gizmos.restore", ["gizmoID": .string(id), "expectedWorkspaceRevision": .number(0)]); return "no error" }
            catch { return MCPSession.errorText(error) }
        }()
        XCTAssertEqual(stale, "The gizmo is installed at active revision \"agent-2\"; pass expectedActiveRevision \"agent-2\" to replace it.")
        let restored = try await call("gizmos.restore", ["gizmoID": .string(id), "expectedWorkspaceRevision": .number(0),
                                                         "expectedActiveRevision": .string("agent-2")])
        XCTAssertEqual(restored["items"]?.arrayValue?.first?["activeRevision"], .string(shipped))
        XCTAssertEqual(try platform.packages.package(id).manifest, try GizmoExamples.packages().first { $0.manifest.id == id }?.manifest)
        let after = try await listed(id)
        XCTAssertNil(after.first?["replacedBundled"])
    }

    func testAReplacedShippedRingActionIsMarkedAndRestoredToItsCompatibilityEntry() async throws {
        let shipped = GizmoManifestV2(id: "tool.builtin.explain", revision: "compat", name: "Explain", origin: .bundled,
            operations: [.init(id: "run", execution: .init(runtime: .native, capability: "legacy.execute"), capabilities: ["legacy.execute"])])
        platform.legacyPackages = [.init(manifest: shipped, directory: directory)]
        var replacement = shipped
        replacement.revision = "2"
        replacement.operations = [.init(id: "run", outputs: [.init(name: "result", type: .text)], execution: .init(runtime: .prompt, instruction: "Mine"))]
        let activated = try await replace(replacement, expectedActiveRevision: "compat")
        XCTAssertEqual(activated["replacedBundled"], .bool(true))
        let marked = try await listed(shipped.id)
        XCTAssertEqual(marked.first?["replacedBundled"], .bool(true))

        _ = try await call("gizmos.restore", ["gizmoID": .string(shipped.id), "expectedWorkspaceRevision": .number(0), "expectedActiveRevision": .string("2")])
        XCTAssertEqual(try platform.package(shipped.id).manifest, shipped, "the shipped entry answers again")
        let entries = try await listed(shipped.id)
        XCTAssertEqual(entries.count, 1, "listed once, not also as a deleted package")
        XCTAssertNil(entries.first?["replacedBundled"])
        XCTAssertNil(entries.first?["deleted"])
    }

    func testInsightsRecordsOneLineWithTheSessionAndTime() throws {
        let suite = "gizmo-bundled-insights-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UsageStatsStore(defaults: defaults)
        store.recordGizmoRun(name: "Explain")
        store.recordBundledReplacement(name: "Explain", gizmoID: "bundled.explain-v2", revision: "agent-2", sessionID: "mcp")

        let reopened = UsageStatsStore(defaults: defaults).snapshot
        XCTAssertEqual(reopened.totalRuns, 1, "a replacement is not a run")
        let event = try XCTUnwrap(reopened.bundledReplacements.first)
        XCTAssertEqual(reopened.bundledReplacements.count, 1)
        let line = event.replacementLine()
        XCTAssertTrue(line.hasPrefix("Explain (bundled.explain-v2) replaced by revision \"agent-2\" from session mcp · "), line)
        XCTAssertTrue(line.contains(event.date.formatted(.dateTime.month(.abbreviated).day().hour().minute())), line)
    }
}
