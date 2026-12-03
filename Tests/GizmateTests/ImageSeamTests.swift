@testable import Gizmate
import XCTest

/// image.join's seam: where a scrolled screenshot repeats the one before it.
final class ImageSeamTests: XCTestCase {
    func testFindsTheOverlapBelowAFixedHeader() {
        let page = (0..<400).map { UInt64($0 * 7 + 1) }
        let header: [UInt64] = Array(repeating: 9, count: 20)
        let a = header + Array(page[20..<200]), b = header + Array(page[140..<320])
        // b's band starts a quarter down (row 50, page row 170), found in a at row 170: a up to it, then b from 50.
        let seam = ImageComponent.seam(a, after: 0, b)
        XCTAssertEqual(seam?.0, 170)
        XCTAssertEqual(seam?.1, 50)
    }

    func testNoOverlapIsNoSeam() {
        XCTAssertNil(ImageComponent.seam((0..<100).map { UInt64($0) }, after: 0, (500..<600).map { UInt64($0) }))
    }
}
