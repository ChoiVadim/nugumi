import SwiftUI

/// Home: the person's own coding agent, in the folder of their tools.
struct HomeSection: View {
    var body: some View {
        DetailCard {
            AgentChatView()
        }
    }
}
