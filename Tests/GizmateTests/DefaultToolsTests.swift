import XCTest
import GizmateToolAgentCore

@testable import Gizmate

/// The arrangement a fresh install starts with: placed once, and never
/// fought over afterwards. Mac Usage was seeded here as a legacy tool until
/// the kit could draw a meter and a chart; it is a bundled package now, so
/// what this file guards is where the shipped gizmos land, not what they are.
@MainActor
final class DefaultToolsTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "default-tools-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private var macUsage: String { GizmoPresentation.placementRef("bundled.mac-usage-v2").storageID }

    func testAFreshInstallGetsTheArrangementIncludingMacUsage() {
        let dock = DockStore(defaults: defaults)
        DefaultTools.seed(dock: dock, defaults: defaults)
        for (id, edge) in DefaultTools.defaultEdges {
            XCTAssertEqual(dock.edge(of: id), edge, "\(id) starts on \(edge)")
        }
        XCTAssertEqual(dock.edge(of: macUsage), .right, "the reading the person asked to have back has somewhere to be")
    }

    /// Seed-once, not ensure-always. Taking one off an edge is an answer.
    func testASecondLaunchDoesNotPutBackWhatTheUserTookOff() {
        let dock = DockStore(defaults: defaults)
        DefaultTools.seed(dock: dock, defaults: defaults)
        dock.dock(macUsage, to: nil)
        XCTAssertNil(dock.edge(of: macUsage))
        DefaultTools.seed(dock: dock, defaults: defaults)
        XCTAssertNil(dock.edge(of: macUsage), "a launch must not re-ask what the user already answered")
    }

    /// The gap that put Mac Usage nowhere: every install that ran the seed
    /// before this build has the flag set, so a gizmo shipped for the first
    /// time is placed into the workspace on the launch that installs it.
    func testAGizmoShippedForTheFirstTimeIsPlacedOnAnInstallThatAlreadySeeded() {
        let dock = DockStore(defaults: defaults)
        defaults.set(true, forKey: DefaultTools.seededDefaultsKey)
        DefaultTools.seed(dock: dock, defaults: defaults)
        XCTAssertNil(dock.edge(of: macUsage), "the seed is spent")

        let before = GizmoWorkspaceV1(revision: 7, ring: .init(), edges: .init(right: ["builtin.saveNote"]))
        let after = DefaultTools.placing(["bundled.mac-usage-v2"], in: before)
        XCTAssertEqual(after?.edges.right, ["builtin.saveNote", "bundled.mac-usage-v2"], "after what is already there")
        XCTAssertEqual(after?.revision, 8, "a placement is a revision, so the agent sees it")
    }

    /// One placement, at install, never repeated: wherever the person moved
    /// it to, the ring included, is where it stays.
    func testAGizmoTheWorkspaceAlreadyPlacesIsLeftAlone() {
        let onAnEdge = GizmoWorkspaceV1(revision: 1, ring: .init(), edges: .init(left: ["bundled.mac-usage-v2"]))
        XCTAssertNil(DefaultTools.placing(["bundled.mac-usage-v2"], in: onAnEdge), "moved to another edge")
        let onTheRing = GizmoWorkspaceV1(revision: 1, ring: .init(slots: [.gizmo("bundled.mac-usage-v2")]), edges: .init())
        XCTAssertNil(DefaultTools.placing(["bundled.mac-usage-v2"], in: onTheRing), "taken to the ring")
        XCTAssertNil(DefaultTools.placing([], in: onAnEdge))
        XCTAssertNil(DefaultTools.placing(["bundled.nothing-ships-this"], in: GizmoWorkspaceV1(revision: 1, ring: .init(), edges: .init())),
                     "the arrangement names no edge for it")
    }

    /// Every bundled gizmo the arrangement names is one this build ships:
    /// an entry naming a package nobody installs is a slot nothing fills.
    func testTheArrangementNamesOnlyBundledGizmosThisBuildShips() throws {
        let shipped = Set(try GizmoExamples.packages().map { GizmoPresentation.placementRef($0.manifest.id).storageID })
        let builtIn = Set([ToolRef.builtIn(.ask).storageID, ToolRef.builtIn(.saveNote).storageID, ToolRef.folderHub.storageID])
        for (id, _) in DefaultTools.defaultEdges where !builtIn.contains(id) {
            XCTAssertTrue(shipped.contains(id), "\(id) is placed by the arrangement but shipped by nothing")
        }
        XCTAssertTrue(shipped.contains(macUsage), "Mac Usage is one of them")
    }
}
