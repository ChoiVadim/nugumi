@testable import Gizmate
import XCTest

/// settings.json writes keys as text; reading one back must give the same key.
final class GlobalShortcutTextTests: XCTestCase {
    func testEveryKindReadsBackFromItsOwnDisplay() throws {
        for text in ["⌃⌥E", "⌥Space", "⇧⌘F5", "⌃⌥←", "⌘⌘", "Mouse 4", "3-finger tap"] {
            let shortcut = try XCTUnwrap(GlobalShortcut(text: text), text)
            XCTAssertEqual(shortcut.displayString, text)
        }
    }

    func testWordsMeanTheSameAsGlyphs() {
        XCTAssertEqual(GlobalShortcut(text: "control+option+e")?.displayString, "⌃⌥E")
        XCTAssertEqual(GlobalShortcut(text: "cmd + shift + space")?.displayString, "⇧⌘Space")
    }

    func testWhatIsNotAKeyIsRefused() {
        for text in ["E", "⌃⌥", "⌃⌃⌃", "Mouse 1", "2-finger tap", "⌃⌥Nope", ""] {
            XCTAssertNil(GlobalShortcut(text: text), text)
        }
    }
}
