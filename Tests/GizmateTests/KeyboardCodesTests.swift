@testable import Gizmate
import XCTest

/// keys.press names keys by their place on a US keyboard; these are the keyCodes macOS gives those places.
final class KeyboardCodesTests: XCTestCase {
    @MainActor func testKeyNamesMatchTheirKeyCodes() {
        let expected: [String: CGKeyCode] = ["a": 0, "s": 1, "z": 6, "v": 9, "b": 11, "q": 12, "t": 17, "1": 18, "5": 23, "=": 24, "0": 29,
                                             "o": 31, "p": 35, "l": 37, "'": 39, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46,
                                             ".": 47, "`": 50, "tab": 48, "space": 49, "esc": 53, "up": 126, "f1": 122, "f12": 111]
        for (name, code) in expected { XCTAssertEqual(Keyboard.codes[name], code, name) }
    }
}
