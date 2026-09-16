import XCTest
@testable import Gizmate

/// tester1 round 2 N13: state_read handed an agent a resident's clipboard
/// history, token-shaped text included, and nothing had said it would.
/// Decided 2026-09-16: no consent in front of it (the agent already runs with
/// the person's access), and the reader is told what it is reading and as whom.
final class GizmoStateReadingDisclosureTests: XCTestCase {
    func testStateReadSaysItHoldsTheScreenAndClipboardAndIsReadAsThePerson() throws {
        let description = try XCTUnwrap(MCPToolCatalog.tool(named: "state_read")?.description)
        XCTAssertTrue(description.contains("collected from this person's screen and clipboard"), description)
        XCTAssertTrue(description.contains("passwords included"), description)
        XCTAssertTrue(description.contains("You read it as the person"), description)
    }

    func testTheInitializeTextSaysTheSame() {
        let text = MCPInstructions.text
        XCTAssertTrue(text.contains("You act as the person whose Mac this is."))
        XCTAssertTrue(text.contains("collected from their screen and clipboard"))
        XCTAssertTrue(text.contains("it asks nobody first"))
    }
}
