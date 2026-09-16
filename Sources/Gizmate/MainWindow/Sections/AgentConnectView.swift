import AppKit
import SwiftUI

/// Body of Home: the line to paste into an agent, and whether one is here.
/// Nothing else — every other word a person would have to read first. One
/// centred column of bounded width: the card is the whole window's height,
/// and three short things pinned to its top-left corner read as unfinished.
struct AgentConnectView: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge

    var body: some View {
        VStack(spacing: 20) {
            Text("Give this to your agent")
                .font(FlowTheme.serif(30))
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
