import AppKit
import SwiftUI
import XCTest
@testable import Gizmate

@MainActor
final class AgentCoreQuestionSheetTests: XCTestCase {
    func testSavedAgentSheetShowsStructuredChoiceCardAndOnlyCancelChrome() throws {
        let question = AgentCoreQuestion(id: "saved", items: [
            .init(question: "Which source?", options: ["Notes", "Web"]),
            .init(question: "Which format?", options: ["Brief", "Normal", "Detailed", "Complete"])
        ])
        for index in question.items.indices {
            let sheet = AgentCoreQuestionSheet(title: "Saved agent", question: question, index: index)
            XCTAssertEqual(sheet.alert.buttons.map(\.title), ["Cancel"])
            let hosting = try XCTUnwrap(sheet.alert.accessoryView as? NSHostingView<ChatChoiceCard>)
            XCTAssertEqual(hosting.rootView.options, question.items[index].options)
            XCTAssertEqual(hosting.rootView.question, question.items[index].question)
            XCTAssertEqual(hosting.rootView.step, index + 1)
            XCTAssertEqual(hosting.rootView.total, 2)
        }
    }

    func testChoosingOptionOrLettingGizmateDecideCompletesTheOriginatingSheet() async throws {
        let question = AgentCoreQuestion(id: "saved", items: [.init(question: "Where?", options: ["Notes", "Mail"])])
        for decide in [false, true] {
            let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
            defer { parent.orderOut(nil) }
            let otherWindow = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
            defer { otherWindow.orderOut(nil) }
            let sheet = AgentCoreQuestionSheet(title: "Saved agent", question: question, index: 0)
            let card = try XCTUnwrap(sheet.alert.accessoryView as? NSHostingView<ChatChoiceCard>).rootView
            let result = Task { await sheet.present(on: parent) }
            for _ in 0..<50 where sheet.alert.window.sheetParent == nil { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertTrue(sheet.alert.window.sheetParent === parent)
            XCTAssertNil(otherWindow.attachedSheet)
            if decide { card.onDecide() } else { card.onAnswer("Mail") }
            let answer = await result.value
            XCTAssertEqual(answer, decide ? "Use your best judgment and continue." : "Mail")
            XCTAssertNil(parent.attachedSheet)
        }
    }

    func testDismissingPendingSheetReturnsCancellationWithoutAnAnswer() async throws {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        defer { parent.orderOut(nil) }
        let sheet = AgentCoreQuestionSheet(title: "Saved agent", question: .init(id: "saved", items: [.init(question: "Where?", options: ["Notes", "Mail"])]), index: 0)
        let result = Task { await sheet.present(on: parent) }
        for _ in 0..<50 where sheet.alert.window.sheetParent == nil { try await Task.sleep(for: .milliseconds(10)) }
        sheet.dismiss()
        let answer = await result.value
        XCTAssertNil(answer)
        XCTAssertNil(parent.attachedSheet)
    }
}
