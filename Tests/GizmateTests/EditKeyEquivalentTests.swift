import AppKit
import Carbon.HIToolbox
import XCTest
@testable import Gizmate

final class EditKeyEquivalentTests: XCTestCase {
    private func press(_ keyCode: Int, prints characters: String, modifiers: NSEvent.ModifierFlags = .command) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: 0, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(keyCode)
        )!
    }

    /// The key is matched by where it is, not by what the layout prints on
    /// it: ⌘V under a Russian layout arrives as "м" and still pastes.
    func testPasteUnderRussianLayout() {
        XCTAssertEqual(
            EditKeyEquivalent.selector(for: press(kVK_ANSI_V, prints: "м")),
            #selector(NSText.paste(_:))
        )
    }

    func testOnlyBareCommandCounts() {
        XCTAssertNil(EditKeyEquivalent.selector(for: press(kVK_ANSI_V, prints: "v", modifiers: [.command, .shift])))
        XCTAssertNil(EditKeyEquivalent.selector(for: press(kVK_ANSI_V, prints: "v", modifiers: [])))
        XCTAssertNil(EditKeyEquivalent.selector(for: press(kVK_ANSI_B, prints: "b")))
    }
}
