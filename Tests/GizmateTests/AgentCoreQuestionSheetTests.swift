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

    func testEscapeKeyEquivalentCancelsPendingSheetWithoutAnAnswer() async throws {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        defer { parent.orderOut(nil) }
        let sheet = AgentCoreQuestionSheet(title: "Saved agent", question: .init(id: "saved", items: [.init(question: "Where?", options: ["Notes", "Mail"])]), index: 0)
        let cancel = try XCTUnwrap(sheet.alert.buttons.first)
        let escape = String(UnicodeScalar(27)!)
        XCTAssertEqual(cancel.keyEquivalent.unicodeScalars.map(\.value), [27])
        let result = Task { await sheet.present(on: parent) }
        for _ in 0..<50 where sheet.alert.window.sheetParent == nil { try await Task.sleep(for: .milliseconds(10)) }
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: sheet.alert.window.windowNumber, context: nil, characters: escape, charactersIgnoringModifiers: escape,
            isARepeat: false, keyCode: 53))
        XCTAssertTrue(sheet.alert.window.performKeyEquivalent(with: event))
        for _ in 0..<100 where parent.attachedSheet != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(parent.attachedSheet, "Escape must dismiss the pending sheet")
        sheet.dismiss() // Always release the continuation if the regression recurs.
        let answer = await result.value
        XCTAssertNil(answer)
    }
}
