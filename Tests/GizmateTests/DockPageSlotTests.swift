import AppKit
import XCTest
@testable import Gizmate

/// A tab switch swaps only the page. Each tool has one live page, so clicking
/// back to the tool whose page is still fading out must fade it back in place,
/// not build it again: rebuilding would move its one web view out of the box on
/// screen and blank the panel (council, 2026-12-14).
@MainActor
final class DockPageSlotTests: XCTestCase {
    func testBackToAPageStillFadingOutReusesItAndDropsTheOneNeverShown() {
        let a = NSView(), b = NSView()
        let slot = DockPageSlot(id: "a", page: a)
        slot.show("b", make: { b }, reused: { XCTFail("b is new") })
        XCTAssertEqual(slot.subviews, [a, b])
        XCTAssertEqual(b.alphaValue, 0, "b waits unseen until its page has drawn")
        XCTAssertEqual(a.alphaValue, 0, "a fades out from the click")

        var reshown = false
        slot.show("a", make: { XCTFail("a is still here and must not be built again"); return NSView() },
                  reused: { reshown = true })
        XCTAssertTrue(reshown, "a hears it is shown again, as a built page does")
        XCTAssertNil(b.superview, "b was never shown, so it goes at once")
        XCTAssertEqual(slot.subviews, [a])
        XCTAssertEqual(a.alphaValue, 1)
    }
}
