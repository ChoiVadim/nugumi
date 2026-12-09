import SwiftUI

/// Home: the person's own coding agent, in the folder of their tools.
/// Not on the opaque `DetailCard`: the chat is an inset, rounded panel over
/// the window's glass, with only a faint fill and a hairline to hold its edge.
struct HomeSection: View {
    var body: some View {
        AgentChatView()
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
