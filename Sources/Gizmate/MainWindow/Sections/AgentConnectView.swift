import AppKit
import SwiftUI

/// A quiet hero and the agent setup command.
struct AgentConnectView: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                HStack(spacing: 28) {
                    VStack(alignment: .leading, spacing: 28) {
                        headline
                        VStack(alignment: .leading, spacing: 18) {
                            if let line = bridge.agentConnectLine {
                                AgentLineBox(line: line)
                            } else {
                                Label("The gizmo command is not built. Run swift build, then relaunch.", systemImage: "exclamationmark.circle")
                                    .font(.system(size: 12))
                                    .foregroundStyle(FlowTheme.inkSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if let server = bridge.agentServer {
                                AgentStatusLine(server: server)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HomeRingPreview(layoutStore: bridge.ringLayout, toolsStore: bridge.tools)
                        .frame(width: min(320, max(240, (geometry.size.width - 92) * 0.36)), height: 320)
                }
                .frame(maxWidth: 1000)
                .padding(32)
                .frame(maxWidth: .infinity)
                .frame(minHeight: geometry.size.height)
            }
            .background(Color.black.opacity(0.24))
        }
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Little tools.")
                    .foregroundStyle(FlowTheme.ink)
                Text("Endless possibilities.")
                    .foregroundStyle(FlowTheme.inkSecondary)
            }
            .font(FlowTheme.serif(38))
            .tracking(-1.2)
            .fixedSize(horizontal: false, vertical: true)

        }
    }


}

/// Uses the same renderer and saved slots as Ring, without editing controls.
private struct HomeRingPreview: View {
    @ObservedObject var layoutStore: RingLayoutStore
    @ObservedObject var toolsStore: ToolsStore
    @EnvironmentObject var bridge: GizmateSettingsBridge

    var body: some View {
        RingDiagram(
            layout: layoutStore.layout,
            tools: bridge.placementTools,
            folders: layoutStore.folders,
            onPick: { _ in },
            onEditFolder: { _ in },
            onClear: { _ in },
            canMove: { _, _ in false },
            onMove: { _, _ in },
            isPreview: true
        )
    }
}

private struct AgentLineBox: View {
    let line: String
    @State private var copied = false
    @State private var resetCopyTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "terminal")
                .font(.system(size: 16))
                .foregroundStyle(FlowTheme.inkTertiary)
            Text(line)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(FlowTheme.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(line, forType: .string)
                resetCopyTask?.cancel()
                resetCopyTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    copied = false
                }
            } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 78, height: 34)
                    .contentShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(HomeCopyButtonStyle())
            .accessibilityLabel(copied ? "Copied setup command" : "Copy setup command")
            .help("Copy the setup prompt to paste into your agent")
        }
        .padding(12)
        .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(FlowTheme.hairline))
        .onDisappear { resetCopyTask?.cancel(); copied = false }
    }
}

private struct HomeCopyButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color(white: 0.12))
            .background(.white.opacity(configuration.isPressed ? 0.7 : hovered ? 1 : 0.9), in: RoundedRectangle(cornerRadius: 8))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
            .onHover { hovered = $0 }
    }
}

private struct AgentStatusLine: View {
    @ObservedObject var server: MCPServer

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: connected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 10))
                .foregroundStyle(FlowTheme.inkSecondary)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(FlowTheme.inkSecondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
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
