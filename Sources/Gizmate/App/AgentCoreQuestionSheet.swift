import AppKit
import SwiftUI

@MainActor
final class AgentCoreQuestionSheet {
    let alert = NSAlert()
    private var selectedAnswer: String?

    init(title: String, question: AgentCoreQuestion, index: Int) {
        alert.messageText = title
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        let item = question.items[index]
        let hosting = NSHostingView(rootView: ChatChoiceCard(
            step: index + 1,
            total: question.items.count,
            question: item.question,
            options: item.options,
            onAnswer: { [weak self] answer in
                guard item.options.contains(answer) else { return }
                self?.choose(answer)
            },
            onDecide: { [weak self] in self?.choose(AgentCoreQuestion.decideAnswer) }
        ))
        hosting.frame = NSRect(x: 0, y: 0, width: 380, height: 1)
        hosting.setFrameSize(NSSize(width: 380, height: hosting.fittingSize.height))
        alert.accessoryView = hosting
    }

    func present(on parent: NSWindow) async -> String? {
        let response = await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: parent) { continuation.resume(returning: $0) }
        }
        return response == .OK ? selectedAnswer : nil
    }

    private func choose(_ answer: String) {
        guard selectedAnswer == nil, let parent = alert.window.sheetParent else { return }
        selectedAnswer = answer
        parent.endSheet(alert.window, returnCode: .OK)
        alert.window.orderOut(nil)
    }

    func dismiss() {
        guard let parent = alert.window.sheetParent else { return }
        parent.endSheet(alert.window, returnCode: .abort)
        alert.window.orderOut(nil)
    }
}
