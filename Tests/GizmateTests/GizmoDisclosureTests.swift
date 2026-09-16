import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 5 N9: the guide said a clipboard or screen resident's name
/// and description must say it keeps passwords, and "Clipboard History / A
/// list of what you copied today." staged without a word.
final class GizmoDisclosureTests: XCTestCase {
    private func history(name: String, summary: String) -> GizmoManifestV2 {
        .init(id: "stranger.history", revision: "1", name: name, summary: summary, origin: .user, experience: .app,
              operations: [.init(id: "capture", execution: .init(runtime: .python, entry: "main.py"))],
              views: [.init(id: "list", component: "list")],
              lifecycle: .init(onClipboardChange: "capture"),
              state: .init(defaultValue: .object(["items": .array([])])))
    }

    func testAClipboardResidentThatDoesNotSaySoIsRefusedWithTheSentence() {
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(history(name: "Clipboard History", summary: "A list of what you copied today."))) { error in
            XCTAssertEqual(error.localizedDescription, "stranger.history keeps everything you copy, because its lifecycle runs onClipboardChange, and that includes passwords; its name and summary do not say so. Add to its summary: \"Keeps everything you copy, passwords included.\" Then call gizmos_stage again.")
        }
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(history(name: "Clipboard History", summary: "Keeps everything you copy, passwords included.")))
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(history(name: "Copied Today (keeps everything you copy, Passwords too)", summary: "")))
    }

    func testAScreenResidentIsHeldToTheSameAndAOneShotScreenshotToolIsNot() {
        var screen = history(name: "Screen Log", summary: "What was on screen.")
        screen.lifecycle = nil
        screen.operations[0].inputs = [.init(name: "shot", type: .image, acquisition: ["screenshot"])]
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(screen)) { error in
            XCTAssertTrue(error.localizedDescription.hasPrefix("stranger.history keeps what it captures from your screen, because it is an app with state whose input comes from the screen"), error.localizedDescription)
        }
        let oneShot = GizmoManifestV2(id: "stranger.table-csv", revision: "1", name: "Table to CSV", origin: .user,
            operations: [.init(id: "extract", inputs: [.init(name: "image", type: .image, acquisition: ["screenshot"])],
                               outputs: [.init(name: "csv", type: .text, delivery: .clipboard)],
                               execution: .init(runtime: .prompt, instruction: "Transcribe the table as CSV."))])
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(oneShot), "a tool keeps nothing it captures")
        XCTAssertNoThrow(try GizmoExamples.packages(), "every bundled example still stages")
    }
}
