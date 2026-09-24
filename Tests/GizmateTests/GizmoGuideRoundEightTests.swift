import XCTest
@testable import Gizmate

/// tester1 round 8, "the three changes that would have removed the most
/// guesses": ten requests built, all with guesses. The page, the prompt and
/// view rules landed with their own fixes; these are the sentences that were
/// still guesses once they had.
final class GizmoGuideRoundEightTests: XCTestCase {
    private let guide = GizmoComponentCatalog.authoringGuide

    func testAFileForThePersonElsewhereIsReportedAsText() {
        XCTAssertTrue(guide.contains("A file the person asked for somewhere else (a zip on their Desktop, a folder they named) is written there by the script and returned as a text output holding its path"))
    }

    func testAnEdgeTabShowsNoValueAndAnUnsuppliedInputIsAField() {
        XCTAssertTrue(guide.contains("On an edge a resident is a tab showing only its icon; everything it has to show is in its panel."))
        XCTAssertTrue(guide.contains("that no control, action input, lifecycle trigger or acquisition supplies is drawn as a field above its views"))
    }

    func testTheOtherTwoChangesAreAlreadyStated() {
        XCTAssertTrue(guide.contains("frontWindow"), "the front app's page is an acquisition")
        XCTAssertTrue(guide.contains("Never drive another application from the script with AppleScript"))
        XCTAssertTrue(guide.contains("A prompt's outputs are text, markdown, number, boolean, record or annotations"))
        XCTAssertTrue(guide.contains("a prompt's output reaches a python operation only in a later run, through an app's action binding it"))
        XCTAssertFalse(guide.contains("a python operation turns the prompt's text into one"), "tester1 round 9 N2: no single run can")
        XCTAssertTrue(guide.contains("a control in a stack or card writes state as the person edits it"))
        XCTAssertTrue(guide.contains("An app needs at least one view"))
    }
}
