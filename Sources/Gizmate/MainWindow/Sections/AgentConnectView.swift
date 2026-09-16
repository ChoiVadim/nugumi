import AppKit
import SwiftUI

/// Body of Home, a hero on one centre axis: the hook, the sub-hook close
/// under it, then after a larger gap the card block — caption, the line to
/// paste, and whether an agent is here. Nothing else: the whole job of the
/// screen is to be pasted from once (DESIGN.md §20).
struct AgentConnectView: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge

    var body: some View {
        VStack(spacing: 0) {
            // Two lines by decision, one sentence each. Left to the width, the
            // break landed mid-sentence ("…Gizmate / keeps it.") at the default
            // window, which reads as a headline that did not fit (DESIGN.md §20).
            Text("Your agent builds it.\nGizmate keeps it.")
                .font(FlowTheme.serif(38))
                .foregroundStyle(FlowTheme.ink)
                .multilineTextAlignment(.center)
            // One line, always: a narrow window shrinks it a little rather
            // than wrapping two words onto a second line under the hook.
            Text("A ring under your cursor and your screen edges, filled by your agent.")
                .font(.system(size: 15))
                .foregroundStyle(FlowTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.top, 10)
            VStack(spacing: 14) {
                Text("Give this to your agent")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(FlowTheme.ink)
                if let line = bridge.agentConnectLine {
                    AgentLineBox(line: line)
                } else {
                    Text("The gizmo command is not built. Run swift build, then relaunch.")
                        .font(.system(size: 12))
                        .foregroundStyle(FlowTheme.inkTertiary)
                }
                if let server = bridge.agentServer {
                    AgentStatusLine(server: server)
                }
            }
            .padding(.top, 44)
        }
        .frame(maxWidth: 560)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
}

private struct AgentLineBox: View {
    let line: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 12) {
            Text(line)
                .font(.system(size: 14, design: .monospaced))
                .foregroundStyle(Color.white)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            SecondaryButton(title: copied ? "Copied" : "Copy", minWidth: 76) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(line, forType: .string)
                copied = true
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(FlowTheme.hairline, lineWidth: 1))
    }
}

private struct AgentStatusLine: View {
    @ObservedObject var server: MCPServer

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(connected ? FlowTheme.accent : FlowTheme.inkTertiary).frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(FlowTheme.inkSecondary)
                .textSelection(.enabled)
        }
    }

    private var connected: Bool {
        if case .listening = server.state { return server.connectionCount > 0 }
        return false
    }

    private var text: String {
        switch server.state {
        case .listening where server.connectionCount == 0: return "Waiting for an agent"
        case .listening: return server.connectionCount == 1 ? "1 agent connected" : "\(server.connectionCount) agents connected"
        case .failed(let reason): return reason
        case .stopped: return "Not running"
        }
    }
}
