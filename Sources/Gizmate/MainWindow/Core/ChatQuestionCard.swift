import GizmateToolAgentCore
import SwiftUI

/// The shared option-only question surface used by the legacy builder and
/// AgentCore Home. It never needs a free-form submission control because the
/// protocol makes every answer a concrete choice.
struct ChatChoiceCard: View {
    let step: Int
    let total: Int
    let question: String
    let options: [String]
    let onAnswer: (String) -> Void
    let onDecide: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if total > 1 {
                Text("\(step) of \(total)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(FlowTheme.inkTertiary)
                    .padding(.top, 12)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
            Text(question)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(FlowTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, total > 1 ? 0 : 16)
                .padding(.bottom, 14)
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                Divider().background(FlowTheme.hairline)
                ChatOptionRow(number: index + 1, label: option) { onAnswer(option) }
            }
            Divider().background(FlowTheme.hairline)
            Button("Let Gizmate decide", action: onDecide)
                .plainButton()
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(FlowTheme.inkSecondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(FlowTheme.subtleFill))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(FlowTheme.hairline, lineWidth: 1))
    }
}

/// One tappable answer.
///
/// The whole row is the target, not the label: a 24pt-tall strip of card that
/// looks like a list item and only responds on the words is the kind of miss
/// people blame on themselves.
struct ChatOptionRow: View {
    let number: Int
    let label: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text("\(number)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(FlowTheme.inkSecondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(FlowTheme.recess))
                Text(label)
                    .font(.system(size: 13))
                    .foregroundStyle(FlowTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(hovering ? FlowTheme.selected : .clear)
        }
        .plainButton()
        .onHover { hovering = $0 }
    }
}
