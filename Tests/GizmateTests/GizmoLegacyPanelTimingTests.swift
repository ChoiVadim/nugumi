import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester2 round 5, "Capture produces no visible result": every Capture run
/// from the Ring ended "Stopped." two seconds in. The result panel opened
/// before the run, and a panel closes itself on any click outside it, so
/// the drag that picks the screen area closed it, and closing it cancelled
/// the run. A built-in's panel opens before the run only when the run has
/// nothing left to acquire; otherwise the progress panel shows while it
/// acquires and the result panel opens on delivery.
@MainActor
final class GizmoLegacyPanelTimingTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() {
        super.setUp()
        suite = "test.legacy-panel-timing.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func operation(_ id: RingActionID) throws -> GizmoOperationV2 {
        let snapshot = GizmoLegacyAdapter.builtIn(id, overrides: BuiltInOverridesStore(defaults: defaults), root: FileManager.default.temporaryDirectory)
        return try XCTUnwrap(snapshot.manifest.operations.first)
    }

    func testCaptureOpensNoPanelBeforeItsScreenshot() throws {
        let capture = try operation(.capture)
        XCTAssertEqual(capture.inputs.map(\.acquisition), [["screenshot"]], "Capture takes its screen area inside the run")
        XCTAssertFalse(GizmateApp.legacyBuiltInPanelOpensBeforeRun(capture, inputs: [:]),
                       "a panel on screen during screencapture -i is closed by the drag, and closing it cancels the run")
    }

    func testExplainOpensItsPanelOnceTheSelectionIsBound() throws {
        let explain = try operation(.explain)
        XCTAssertTrue(GizmateApp.legacyBuiltInPanelOpensBeforeRun(explain, inputs: ["source": .inline(.string("The expert tool"))]),
                      "the gesture already read the selection; the panel is the immediate feedback")
        XCTAssertFalse(GizmateApp.legacyBuiltInPanelOpensBeforeRun(explain, inputs: [:]),
                       "an empty selection goes to ask, and a click into the ask field must not close a panel and cancel the run")
    }

    func testSummarizeOpensItsPanelWithNothingToAcquire() throws {
        let summarize = try operation(.summarize)
        XCTAssertTrue(summarize.inputs.allSatisfy { $0.acquisition.isEmpty })
        XCTAssertTrue(GizmateApp.legacyBuiltInPanelOpensBeforeRun(summarize, inputs: [:]))
    }
}
