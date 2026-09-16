import XCTest
@testable import Gizmate

@MainActor
final class OnboardingFlowTests: XCTestCase {
    /// A model whose Full Disk Access probe never resolves, so `fdaGranted`
    /// stays false and `nextPermission` is decided by the two flags under test.
    private func makeModel(mode: OnboardingModel.Mode) -> OnboardingModel {
        OnboardingModel(mode: mode, fullDiskAccessProbe: { false })
    }

    /// Declining Screen Recording must not strand the user: "Set up later"
    /// closes the window and reports the run as skipped, so the main window
    /// (and its Providers page) can take over.
    func testSkipWithRequiredPermissionMissingClosesAsSkipped() {
        let model = makeModel(mode: .firstRun)
        model.axTrusted = true
        model.scrTrusted = false
        var finished: Bool?
        var closed = false
        model.onFinished = { finished = $0 }
        model.requestClose = { closed = true }

        XCTAssertEqual(model.nextPermission, .screenRecording)
        model.skipAction()

        XCTAssertEqual(finished, true)
        XCTAssertTrue(closed)
    }

    /// With both required permissions granted, leaving is a completion even
    /// when the optional Full Disk Access is still missing.
    func testSkipWithRequiredPermissionsGrantedClosesAsCompleted() {
        let model = makeModel(mode: .review)
        model.axTrusted = true
        model.scrTrusted = true
        var finished: Bool?
        model.onFinished = { finished = $0 }
        model.requestClose = {}

        XCTAssertEqual(model.nextPermission, .fullDiskAccess)
        model.skipAction()

        XCTAssertEqual(finished, false)
    }

    /// The button's job follows the first missing permission, and Full Disk
    /// Access is only ever offered after the two required ones.
    func testPrimaryTitleFollowsNextPermission() {
        let model = makeModel(mode: .review)
        model.axTrusted = false
        model.scrTrusted = false
        XCTAssertEqual(model.primaryTitle, "Open Accessibility Settings")
        model.axTrusted = true
        XCTAssertEqual(model.primaryTitle, "Allow Screen Capture")
        model.scrTrusted = true
        XCTAssertEqual(model.primaryTitle, "Open Full Disk Access Settings")
        XCTAssertEqual(model.stageText, "Optional")
    }
}
