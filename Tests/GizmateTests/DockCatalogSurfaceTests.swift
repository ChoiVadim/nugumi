import GizmateToolAgentCore
import XCTest
@testable import Gizmate

/// A gizmo earns a place on the edge dock exactly when it has something to
/// show while nothing is running — `.surface` is the one result that's true
/// of. Every other result is still something you summon, and a tab for one
/// of those would be a second launcher, which is what the dock replaced.
@MainActor
final class DockCatalogSurfaceTests: XCTestCase {
    func testASurfaceGizmoIsDockable() {
        let host = StubSettingsHost()
        var tool = GizmateTool()
        tool.name = "Downloads"
        tool.kind = .python
        tool.output = .surface
        tool.layout = .list(row: .text(.key("name")), empty: "Nothing")
        host.tools.save(tool)

        let ids = DockCatalog.gizmos(host: host).map(\.id)
        XCTAssertEqual(ids, [ToolRef.generated(tool.id).storageID])
    }

    /// Named and left `.python`/usable on purpose: an *unnamed* tool would
    /// already be dropped by `ToolsStore.usableTools()` before `gizmos` ever
    /// sees it, which would make this pass whether or not the `.output ==
    /// .surface` filter still existed. Giving it a name is what keeps this
    /// test honest about which line it's guarding.
    func testANonSurfaceGizmoIsNotDockable() {
        let host = StubSettingsHost()
        var tool = GizmateTool()
        tool.name = "Copy loud"
        tool.kind = .python
        tool.output = .clipboard
        host.tools.save(tool)

        XCTAssertEqual(DockCatalog.gizmos(host: host).count, 0)
    }

    func testInstalledBuiltInAppReplacesTheResidentWithoutChangingItsPlacementID() throws {
        let host = StubSettingsHost()
        let manifest = try host.install(id: ToolRef.builtIn(.ask).storageID, experience: .app)
        let items = DockCatalog.all(host: host)
        let replacement = try XCTUnwrap(items.first { $0.id == manifest.id })
        XCTAssertEqual(items.filter { $0.id == manifest.id }.count, 1)
        XCTAssertEqual(replacement.title, manifest.name)
        XCTAssertFalse(DockCatalog.gizmos(host: host).contains { $0.id == manifest.id })
        XCTAssertFalse(DockCatalog.placeableIDs(host: host).contains(
            ToolRef.generated(GizmoPresentation.toolID(manifest.id)).storageID))
        // The legacy Ask transcript is deliberately unavailable on this host:
        // rendering proves the replacement resolves its package surface.
        XCTAssertFalse(replacement.makeView().translatesAutoresizingMaskIntoConstraints)
    }

    func testInstalledToolAliasKeepsPanelPlacementWithoutAWaitingResident() throws {
        let host = StubSettingsHost()
        let manifest = try host.install(id: ToolRef.builtIn(.ask).storageID, experience: .tool)
        XCTAssertFalse(DockCatalog.knownIDs(host: host).contains(manifest.id))
        XCTAssertTrue(DockCatalog.placeableIDs(host: host).contains(manifest.id))
        XCTAssertFalse(DockCatalog.placeableIDs(host: host).contains(
            ToolRef.generated(GizmoPresentation.toolID(manifest.id)).storageID))
    }

    func testCatalogUsesInstalledIconSnapshotWithoutRevalidatingPackageFiles() throws {
        let host = StubSettingsHost()
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect width="10" height="10"/></svg>"#
        for id in [ToolRef.builtIn(.ask).storageID, "user.catalog-icon"] {
            let manifest = GizmoManifestV2(id: id, revision: "1", name: "Catalog icon",
                icon: "icon.svg", origin: .user, experience: .app,
                operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Run"))],
                views: [.init(id: "main", component: "text")])
            let draft = try host.platform.packages.stage(manifest, files: [
                "icon.svg": Data(svg.utf8), "readme.txt": Data("Original".utf8),
            ])
            _ = try host.platform.packages.save(draft.id)
            let package = try host.platform.package(id)
            let placementID = GizmoPresentation.placementRef(id).storageID
            let expectedIcon = RingIconKind.file(package.directory.appendingPathComponent("icon.svg"))
            XCTAssertEqual(DockCatalog.item(id: placementID, host: host)?.icon, expectedIcon)

            // Rendering a tab must not scan unrelated package contents. The
            // explicit package access used for execution still enforces integrity.
            try Data("Modified".utf8).write(to: package.directory.appendingPathComponent("readme.txt"))
            XCTAssertEqual(DockCatalog.item(id: placementID, host: host)?.icon, expectedIcon)
            XCTAssertThrowsError(try host.platform.package(id)) { error in
                XCTAssertEqual(error as? GizmoPlatformError, .immutableRevision)
            }
        }
    }

    /// The path an MCP placement takes into a dock: `workspace_apply` writes
    /// the versioned workspace, the app projects it into `DockStore`, and
    /// `EdgeDockController.dockItems()` resolves each id there through this
    /// catalog. A gizmo that survives the first two steps and fails the third
    /// is an edge holding one id and showing nothing — the first thing the
    /// right-edge report (`docs/qa/reports/2026-09-16-tester2.md`) had to rule
    /// out, so it stays ruled out here.
    func testAnAppGizmoPlacedOnAnEdgeOverMCPResolvesAsThatEdgesSurface() async throws {
        let host = StubSettingsHost()
        let manifest = try host.install(id: "tester1.clipboard-history", experience: .app)
        let workspace = GizmoWorkspaceStore(root: host.platform.root)
        let tools = GizmoHostTools(
            platform: host.platform,
            library: GizmoLibraryService(packages: host.platform.packages, workspace: workspace)
        )

        _ = try await tools.handle(
            "workspace.apply",
            params: .object([
                "expectedRevision": .number(0),
                "operations": .array([
                    .object([
                        "op": .string("setEdge"),
                        "edge": .string("right"),
                        "gizmoIDs": .array([.string(manifest.id)]),
                    ]),
                    .object([
                        "op": .string("setDismissal"),
                        "gizmoID": .string(manifest.id),
                        "dismissal": .string("pinned"),
                    ]),
                ]),
            ]),
            sessionID: "mcp"
        )
        GizmoWorkspaceLegacyProjection.apply(
            workspace.snapshot(),
            ring: host.ringLayout,
            dock: host.dock,
            overrides: host.builtInOverrides,
            manifests: host.platform.catalog,
            defaults: host.defaults
        )

        let placed = host.dock.items(on: .right)
        XCTAssertEqual(placed.count, 1)
        let id = try XCTUnwrap(placed.first)
        XCTAssertEqual(id, ToolRef.generated(GizmoPresentation.toolID(manifest.id)).storageID)
        let item = try XCTUnwrap(
            DockCatalog.item(id: id, host: host),
            "the right edge holds an id the catalog cannot resolve, so it would never reveal"
        )
        XCTAssertEqual(item.title, manifest.name)
        XCTAssertEqual(host.dock.dismissal(of: id), .pinned)
        // Rendering proves the surface itself resolves, not just the tab.
        XCTAssertFalse(item.makeView().translatesAutoresizingMaskIntoConstraints)
    }

    func testBuiltInCanBecomeAnAppWhileAnOrdinaryPackageUsesItsProjectedID() throws {
        let host = StubSettingsHost()
        let builtIn = try host.install(id: ToolRef.builtIn(.explain).storageID, experience: .app)
        let ordinary = try host.install(id: "user.board", experience: .app)
        let ordinaryID = ToolRef.generated(GizmoPresentation.toolID(ordinary.id)).storageID
        let items = DockCatalog.all(host: host)
        XCTAssertEqual(items.filter { $0.id == builtIn.id }.count, 1)
        XCTAssertEqual(items.filter { $0.id == ordinaryID }.count, 1)
        XCTAssertEqual(DockCatalog.gizmos(host: host).map(\.id), [ordinaryID])
        XCTAssertTrue(DockCatalog.placeableIDs(host: host).isSuperset(of: [builtIn.id, ordinaryID]))
    }
}

/// The smallest `SettingsHost` `DockCatalog` needs: `tools`, the platform,
/// and the three stores a workspace projects into. `tools` is a real,
/// disk-backed `ToolsStore` under a scratch directory — the same isolation
/// `ToolsStoreTests` uses — because `gizmos` reads it through
/// `usableTools()`, a real filter over real data, not something worth
/// mocking; `dock`, `ringLayout` and `builtInOverrides` are real stores on a
/// scratch defaults suite for the same reason. Everything else on
/// `SettingsHost` is wired to `fatalError` on purpose: if a later test on
/// this stub needs one, the crash names exactly which member still wants a
/// real body.
@MainActor
private final class StubSettingsHost: SettingsHost {
    private let toolsDirectory = FileManager.default.temporaryDirectory
        .appending(path: "gizmate-dock-catalog-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    lazy var tools = ToolsStore(directoryURL: toolsDirectory, migrateLegacy: false)
    private let defaultsSuite = "gizmate-dock-catalog-\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: defaultsSuite)!
    lazy var builtInOverrides = BuiltInOverridesStore(defaults: defaults)
    lazy var dock = DockStore(defaults: defaults)
    lazy var ringLayout = RingLayoutStore(defaults: defaults)
    lazy var platform = GizmoPlatform(root: toolsDirectory.appendingPathComponent("Platform"))
    var gizmoPlatformService: GizmoPlatform? { platform }
    var gizmoUIContext: GizmoUIContext? = GizmoUIContext()

    func install(id: String, experience: GizmoExperienceV2) throws -> GizmoManifestV2 {
        let manifest = GizmoManifestV2(id: id, revision: "1", name: "Updated \(id)", origin: .user,
            experience: experience,
            operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Run"))],
            views: [.init(id: "main", component: "text")])
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        return manifest
    }

    deinit {
        try? FileManager.default.removeItem(at: toolsDirectory)
        UserDefaults.standard.removePersistentDomain(forName: defaultsSuite)
    }

    func makeSettingsSnapshot() -> SettingsSnapshot { fatalError("unused by DockCatalogSurfaceTests") }
    func performSettingsIntent(_ intent: SettingsIntent) { fatalError("unused by DockCatalogSurfaceTests") }
    var usageStats: UsageStatsStore { fatalError("unused by DockCatalogSurfaceTests") }
    var snippets: SnippetsStore { fatalError("unused by DockCatalogSurfaceTests") }
    var notes: NotesStore { fatalError("unused by DockCatalogSurfaceTests") }
    var folderHub: FolderHubStore { fatalError("unused by DockCatalogSurfaceTests") }
    var askConversation: AskConversationStore { fatalError("unused by DockCatalogSurfaceTests") }
    var surfaceRows: SurfaceRowsCache { fatalError("unused by DockCatalogSurfaceTests") }
    func refreshSurface(_ tool: GizmateTool) async -> SurfaceRefreshOutcome {
        fatalError("unused by DockCatalogSurfaceTests")
    }
    func approveSurface(_ tool: GizmateTool) async -> SurfaceRefreshOutcome {
        fatalError("unused by DockCatalogSurfaceTests")
    }
    func runTool(_ tool: GizmateTool, selection: String) { fatalError("unused by DockCatalogSurfaceTests") }
    func performBuiltIn(_ id: RingActionID) { fatalError("unused by DockCatalogSurfaceTests") }
    func presentMainWindow(section: MainWindowSection?) { fatalError("unused by DockCatalogSurfaceTests") }
    func cloudProviderHasCredentials(_ provider: CloudProvider) -> Bool {
        fatalError("unused by DockCatalogSurfaceTests")
    }
    func runCloudTest(for provider: CloudProvider) async -> CloudTestResult {
        fatalError("unused by DockCatalogSurfaceTests")
    }
    var bootstrapState: BootstrapState { fatalError("unused by DockCatalogSurfaceTests") }
    func refreshBootstrap() { fatalError("unused by DockCatalogSurfaceTests") }
    var ollamaModels: [OllamaModelOption] { fatalError("unused by DockCatalogSurfaceTests") }
    var appVersionString: String { fatalError("unused by DockCatalogSurfaceTests") }
    var isAppBundle: Bool { fatalError("unused by DockCatalogSurfaceTests") }
    var availableUpdateVersion: String? { fatalError("unused by DockCatalogSurfaceTests") }
    func installAvailableUpdate() { fatalError("unused by DockCatalogSurfaceTests") }
}
