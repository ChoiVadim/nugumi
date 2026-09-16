import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 F39, N4, N5, one cause: the agent kind was removed on 2026-09-16
/// and every install that held one was left to its own devices. A V2
/// package whose manifest names the removed runtime vanished from the list
/// while its ring slot stayed; a legacy tool of the removed kind ran as a
/// prompt and failed a minute later with the wrong message; a retained
/// revision of one answered restore with a decode trace. The one decision:
/// such a gizmo is unavailable, with the reason, everywhere it can be seen,
/// and only delete acts on it.
@MainActor
final class GizmoUnavailablePackageTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-unavailable-\(UUID().uuidString)"))
    }

    /// An installed python gizmo whose stored manifest is then rewritten to
    /// the removed runtime, the way a package activated before the removal
    /// reads after it.
    @discardableResult
    private func installRemovedRuntime(_ platform: GizmoPlatform, id: String = "user.briefing") throws -> URL {
        let manifest = GizmoManifestV2(id: id, revision: "1", name: "Briefing", origin: .user,
            operations: [.init(id: "run", outputs: [.init(name: "text", type: .text)], execution: .init(runtime: .python, entry: "main.py"))])
        let draft = try platform.packages.stage(manifest, files: ["main.py": Data("print()\n".utf8)])
        let installed = try platform.packages.save(draft.id)
        let file = installed.directory.appendingPathComponent("manifest.json")
        let text = try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "\"python\"", with: "\"agent\"")
        try text.write(to: file, atomically: true, encoding: .utf8)
        platform.packages.reload()
        return installed.directory
    }

    /// A migrated legacy tool: `legacy.execute` around the tool's own JSON,
    /// whose kind is the removed one.
    private func installLegacyAgent(_ platform: GizmoPlatform, id: String = "tool.A8157988-4642-4420-88E2-B8D7859365CE") throws {
        let definition: GizmoValueV2 = .object(["id": .string("A8157988-4642-4420-88E2-B8D7859365CE"), "name": .string("Claude Code Latest"),
                                                "kind": .string("agent"), "input": .string("none"), "output": .string("panel"), "prompt": .string("Act as a web research agent")])
        let manifest = GizmoManifestV2(id: id, revision: "r1", name: "Claude Code Latest", origin: .user,
            operations: [.init(id: "run", outputs: [.init(name: "result", type: .text, required: false)],
                               execution: .init(runtime: .native, capability: "legacy.execute", config: ["definition": definition, "script": .string(""), "delivery": .string("panel")]),
                               capabilities: ["legacy.execute"])],
            views: [.init(id: "result", component: "text", bindings: ["content": .init(source: .output, operation: "run", name: "result")])])
        let draft = try platform.packages.stage(manifest, files: [:])
        // save() hands back the package it installed, and this one is
        // unavailable the moment the store reloads, so the hand-back throws.
        _ = try? platform.packages.save(draft.id)
        platform.packages.reload()
    }

    func testAPackageWhoseRuntimeWasRemovedIsUnavailableWithTheReasonAndNotGone() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try installRemovedRuntime(platform)

        let reloaded = GizmoPackageStore(root: directory)
        XCTAssertEqual(reloaded.packages.map(\.manifest.id), [], "it cannot run, so it is not installed")
        let entry = try XCTUnwrap(reloaded.unavailable.first)
        XCTAssertEqual(entry.id, "user.briefing")
        XCTAssertEqual(entry.name, "Briefing")
        XCTAssertEqual(entry.revision, "1")
        XCTAssertTrue(entry.reason.contains("agent") && entry.reason.contains("2026-09-16"), entry.reason)
        XCTAssertEqual(reloaded.deletedIDs(), [], "unavailable is not deleted: nothing can restore it")
        XCTAssertThrowsError(try platform.package("user.briefing")) { error in
            XCTAssertEqual(error as? GizmoPlatformError, .unavailable("user.briefing", reason: entry.reason))
        }
    }

    func testALegacyToolOfTheRemovedKindIsUnavailableWithTheReason() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try installLegacyAgent(platform)

        XCTAssertEqual(platform.packages.packages.map(\.manifest.id), [])
        let entry = try XCTUnwrap(platform.packages.unavailable.first)
        XCTAssertEqual(entry.name, "Claude Code Latest")
        XCTAssertEqual(entry.revision, "r1")
        XCTAssertTrue(entry.reason.contains("agent") && entry.reason.contains("2026-09-16"), entry.reason)
        XCTAssertFalse(platform.catalog.contains { $0.id == "tool.A8157988-4642-4420-88E2-B8D7859365CE" })
    }

    func testTheHostSaysUnavailableEverywhereAndOnlyDeleteActs() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try installRemovedRuntime(platform)
        let workspace = GizmoWorkspaceStore(root: directory)
        let host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: workspace))
        let session = MCPSession.sessionID
        let reason = try XCTUnwrap(platform.packages.unavailable.first).reason

        // Its slot is the user's; it stays, and it can still be placed.
        _ = try await host.handle("workspace.apply", params: .object(["expectedRevision": .number(0), "operations": .array([
            .object(["op": .string("setRingSlot"), "path": .array([]), "index": .number(0), "item": .object(["kind": .string("gizmo"), "id": .string("user.briefing")])])
        ])]), sessionID: session)

        let listed = try await host.handle("gizmos.list", params: .object([:]), sessionID: session)
        let entry = try XCTUnwrap(listed["gizmos"]?.arrayValue?.first { $0["id"] == .string("user.briefing") })
        XCTAssertEqual(entry["unavailable"], .string(reason))
        XCTAssertEqual(entry["enabled"], .bool(false))
        XCTAssertEqual(entry["reachable"], .bool(true))
        XCTAssertEqual(entry["activeRevision"], .string("1"))

        let inspected = try await host.handle("gizmos.inspect", params: .object(["gizmoID": .string("user.briefing")]), sessionID: session)
        XCTAssertEqual(inspected["unavailable"], .string(reason))
        XCTAssertEqual(inspected["activeRevision"], .string("1"))

        func failure(_ method: String, _ params: GizmoValueV2) async -> String {
            do { _ = try await host.handle(method, params: params, sessionID: session); return "no error" } catch { return MCPSession.errorText(error) }
        }
        let ran = await failure("gizmos.run", .object(["gizmoID": .string("user.briefing")]))
        XCTAssertTrue(ran.contains(reason), ran)
        let opened = await failure("gizmos.open", .object(["gizmoID": .string("user.briefing")]))
        XCTAssertTrue(opened.contains(reason), opened)
        let restored = await failure("gizmos.restore", .object(["gizmoID": .string("user.briefing"), "revision": .string("1"), "expectedWorkspaceRevision": .number(1)]))
        XCTAssertTrue(restored.contains(reason), restored)
        XCTAssertFalse(restored.contains("Cannot initialize"), "a reason, not a decode trace: \(restored)")

        let deleted = try await host.handle("gizmos.delete", params: .object([
            "gizmoID": .string("user.briefing"), "expectedActiveRevision": .string("1"), "expectedWorkspaceRevision": .number(1),
        ]), sessionID: session)
        XCTAssertEqual(deleted["workspace"]?["ring"]?["slots"]?.arrayValue?.first, .object(["kind": .string("empty")]), "delete clears the slot")
        XCTAssertTrue(platform.packages.unavailable.isEmpty)
        let after = try await host.handle("gizmos.list", params: .object([:]), sessionID: session)
        XCTAssertFalse(after["gizmos"]?.arrayValue?.contains { $0["id"] == .string("user.briefing") } ?? true)
    }

    func testAnUnavailableToolKeepsItsRingSlotAndSaysSo() {
        let tool = GizmoPresentation.unavailableTool(id: "user.briefing", name: "Briefing", reason: "made with the agent runtime")
        XCTAssertEqual(tool.unavailableReason, "made with the agent runtime")
        XCTAssertEqual(tool.target, "gizmo:user.briefing")
        var ran: GizmateTool?
        let items = RingBuilder.slots(
            configuration: RingConfiguration(layout: RingLayout(slots: [.tool(tool.id)]), tools: [tool]),
            handlers: RingActionHandlers(tool: { ran = $0 }),
            dismiss: {}
        )
        let item = try? XCTUnwrap(items.first ?? nil)
        XCTAssertEqual(item?.label, "Briefing (unavailable)")
        item?.handler()
        XCTAssertEqual(ran?.id, tool.id, "pressing it runs the tool, whose run says the reason")
    }

    func testAnUnavailableAppKeepsItsEdgeTab() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try installRemovedRuntime(platform)
        let suite = "GizmoUnavailablePackageTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = StubUnavailableHost(platform: platform, tools: ToolsStore(directoryURL: directory.appendingPathComponent("tools"), migrateLegacy: false),
                                       builtInOverrides: BuiltInOverridesStore(defaults: defaults))
        let items = DockCatalog.gizmos(host: host)
        let item = try XCTUnwrap(items.first { $0.title == "Briefing" })
        XCTAssertEqual(item.id, GizmoPresentation.placementRef("user.briefing").storageID)
        XCTAssertTrue(DockCatalog.placeableIDs(host: host).contains(item.id))
        _ = item.makeView()
    }
}

private final class StubUnavailableHost: SettingsHost {
    let platform: GizmoPlatform
    let tools: ToolsStore
    let builtInOverrides: BuiltInOverridesStore
    init(platform: GizmoPlatform, tools: ToolsStore, builtInOverrides: BuiltInOverridesStore) {
        self.platform = platform; self.tools = tools; self.builtInOverrides = builtInOverrides
    }
    var gizmoPlatformService: GizmoPlatform? { platform }
    func makeSettingsSnapshot() -> SettingsSnapshot { fatalError("unused") }
    func performSettingsIntent(_ intent: SettingsIntent) { fatalError("unused") }
    var usageStats: UsageStatsStore { fatalError("unused") }
    var snippets: SnippetsStore { fatalError("unused") }
    var notes: NotesStore { fatalError("unused") }
    var ringLayout: RingLayoutStore { fatalError("unused") }
    var dock: DockStore { fatalError("unused") }
    var folderHub: FolderHubStore { fatalError("unused") }
    var askConversation: AskConversationStore { fatalError("unused") }
    var surfaceRows: SurfaceRowsCache { fatalError("unused") }
    func refreshSurface(_ tool: GizmateTool) async -> SurfaceRefreshOutcome { fatalError("unused") }
    func approveSurface(_ tool: GizmateTool) async -> SurfaceRefreshOutcome { fatalError("unused") }
    func runTool(_ tool: GizmateTool, selection: String) { fatalError("unused") }
    func performBuiltIn(_ id: RingActionID) { fatalError("unused") }
    func presentMainWindow(section: MainWindowSection?) { fatalError("unused") }
    func cloudProviderHasCredentials(_ provider: CloudProvider) -> Bool { fatalError("unused") }
    func runCloudTest(for provider: CloudProvider) async -> CloudTestResult { fatalError("unused") }
    var bootstrapState: BootstrapState { fatalError("unused") }
    func refreshBootstrap() { fatalError("unused") }
    var ollamaModels: [OllamaModelOption] { fatalError("unused") }
    var appVersionString: String { fatalError("unused") }
    var isAppBundle: Bool { fatalError("unused") }
    var availableUpdateVersion: String? { fatalError("unused") }
    func installAvailableUpdate() { fatalError("unused") }
}
