import AppKit
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 10, request 7: "the URL I just copied" had no port, so the
/// script read the clipboard with pbpaste, a preview meant overwriting the
/// person's clipboard first, and the headless contract could not be
/// followed. The clipboard is an acquisition beside selection: its text for
/// a text port, one record {text, changeCount} for a record port.
@MainActor
final class GizmoClipboardAcquisitionTests: XCTestCase {
    private func board() -> NSPasteboard {
        let pasteboard = NSPasteboard(name: .init("gizmate-clipboard-acquire-\(UUID().uuidString)"))
        addTeardownBlock { pasteboard.releaseGlobally() }
        return pasteboard
    }

    private func cleaner(port: GizmoPortV2) -> GizmoManifestV2 {
        .init(id: "user.clean-url", revision: "1", name: "Clean URL", origin: .user,
              operations: [.init(id: "run", inputs: [port], outputs: [.init(name: "url", type: .text, delivery: .clipboard)],
                                 execution: .init(runtime: .python, entry: "main.py"))])
    }

    func testTheCatalogListsClipboardAsAnAcquisitionWithItsPermission() {
        XCTAssertTrue(GizmoComponentCatalog.acquisitions.contains("clipboard"))
        let permission = GizmoComponentCatalog.permissions["input.clipboard"] ?? ""
        XCTAssertTrue(permission.contains("Implied by acquisition clipboard"), permission)
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(cleaner(port: .init(name: "url", type: .text, acquisition: ["clipboard", "ask"]))))
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(cleaner(port: .init(name: "copy", type: .record, acquisition: ["clipboard"]))))
    }

    func testATextPortGetsTheCopiedTextAndARecordPortGetsTextAndChangeCount() throws {
        let pasteboard = board()
        pasteboard.clearContents()
        pasteboard.setString("https://example.com/a?utm_source=x", forType: .string)
        let count = pasteboard.changeCount
        let text = try ClipboardAcquisition.value(for: .init(name: "url", type: .text, acquisition: ["clipboard"]), from: pasteboard)
        XCTAssertEqual(text.value, .string("https://example.com/a?utm_source=x"))
        let record = try ClipboardAcquisition.value(for: .init(name: "copy", type: .record, acquisition: ["clipboard"]), from: pasteboard)
        XCTAssertEqual(record.value, .object(["text": .string("https://example.com/a?utm_source=x"), "changeCount": .number(Double(count))]))
    }

    func testAClipboardWithoutTextIsAMissingInputForATextPortAndACountOnlyRecord() throws {
        let pasteboard = board()
        pasteboard.clearContents()
        XCTAssertThrowsError(try ClipboardAcquisition.value(for: .init(name: "url", type: .text, acquisition: ["clipboard", "ask"]), from: pasteboard)) { error in
            XCTAssertEqual(error as? GizmoPlatformError, .missingInput("url"), "so the port's next provider is tried")
        }
        let record = try ClipboardAcquisition.value(for: .init(name: "copy", type: .record, acquisition: ["clipboard"]), from: pasteboard)
        XCTAssertEqual(record.value, .object(["changeCount": .number(Double(pasteboard.changeCount))]))
    }

    func testStagingRefusesAClipboardPortThatIsNeitherTextNorOneRecord() {
        for port in [GizmoPortV2(name: "n", type: .number, acquisition: ["clipboard"]),
                     GizmoPortV2(name: "many", type: .text, multiple: true, acquisition: ["clipboard"])] {
            XCTAssertThrowsError(try GizmoComponentCatalog.validate(cleaner(port: port)), port.name) { error in
                let message = error.localizedDescription
                XCTAssertTrue(message.contains("clipboard"), message)
                XCTAssertTrue(message.contains("record"), message)
                XCTAssertTrue(message.contains("\"\(port.name)\""), message)
            }
        }
    }

    func testTheGuideSaysWhatTheClipboardSuppliesAndHowToPassItHeadlessly() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("clipboard = the clipboard's text"), guide)
        XCTAssertTrue(guide.contains("{text, changeCount}"), guide)
    }
}
