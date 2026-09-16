import XCTest
@testable import Gizmate

@MainActor
final class OnboardingFlowTests: XCTestCase {
    /// Declining Screen Recording must not strand the user: "Set up later"
    /// closes the window and reports the run as skipped, so the main window
    /// can take over.
    func testSkipWithRequiredPermissionMissingClosesAsSkipped() {
        let model = OnboardingModel(mode: .firstRun)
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

    /// With both permissions granted there is nothing left to ask for, and
    /// leaving is a completion.
    func testSkipWithRequiredPermissionsGrantedClosesAsCompleted() {
        let model = OnboardingModel(mode: .review)
        model.axTrusted = true
        model.scrTrusted = true
        var finished: Bool?
        model.onFinished = { finished = $0 }
        model.requestClose = {}

        XCTAssertNil(model.nextPermission)
        model.skipAction()

        XCTAssertEqual(finished, false)
    }

    /// The button's job follows the first missing permission, and the stage
    /// label counts the same two steps.
    func testPrimaryTitleFollowsNextPermission() {
        let model = OnboardingModel(mode: .review)
        model.axTrusted = false
        model.scrTrusted = false
        XCTAssertEqual(model.primaryTitle, "Open Accessibility Settings")
        XCTAssertEqual(model.stageText, "Step 1 of 2")
        model.axTrusted = true
        XCTAssertEqual(model.primaryTitle, "Allow Screen Capture")
        XCTAssertEqual(model.stageText, "Step 2 of 2")
        model.scrTrusted = true
        XCTAssertEqual(model.primaryTitle, "Continue")
        XCTAssertEqual(model.stageText, "Ready")
    }
}
