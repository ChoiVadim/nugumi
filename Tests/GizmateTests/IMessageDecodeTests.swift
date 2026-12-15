@testable import Gizmate
import XCTest

/// Messages keeps most texts only in `attributedBody`; the hand reader must get every length right.
final class IMessageDecodeTests: XCTestCase {
    func testDecodesShortLongAndVeryLongTexts() {
        for text in ["hi 👋", "Привет, как дела? 안녕하세요", String(repeating: "a", count: 130), String(repeating: "길", count: 600)] {
            let blob = NSArchiver.archivedData(withRootObject: NSAttributedString(string: text))
            XCTAssertEqual(IMessageComponent.decode(blob), text, "length \(text.utf8.count)")
        }
        XCTAssertNil(IMessageComponent.decode(Data("not a typedstream".utf8)))
    }

    func testDatesFromBothEras() {
        // 2024-01-01T00:00:00Z: 725760000 s after 2001.
        XCTAssertEqual(IMessageComponent.ms(Int64(725_760_000) * 1_000_000_000), 1_704_067_200_000)
        XCTAssertEqual(IMessageComponent.ms(Int64(725_760_000)), 1_704_067_200_000)
    }
}
