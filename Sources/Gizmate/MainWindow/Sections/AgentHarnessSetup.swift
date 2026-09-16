import AppKit
import SwiftUI

/// Body of the Coding agents page: is the server up, which agents are
/// installed, one click to connect each, and the config for everything else.
struct AgentsTab: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let server = bridge.agentServer {
                MCPServerStatusCard(server: server, shim: bridge.mcpShimURL)
            }
            SubCard {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Agents on this Mac")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(FlowTheme.ink)
                    Text("Connect runs the agent's own registration command. After that, ask it for a gizmo in its chat; Gizmate builds, previews, installs and places it.")
                        .font(.system(size: 12))
                        .foregroundStyle(FlowTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(AgentHarness.allCases) { harness in
                        AgentHarnessRow(harness: harness)
                        if harness != AgentHarness.allCases.last {
                            Divider().background(FlowTheme.hairline)
                        }
                    }
                }
            }
            OtherMCPClientsCard(shim: bridge.mcpShimURL, socket: bridge.mcpSocketOverride)
            InlineInfoRow(text: "A first run can take a minute while Gizmate installs the Python runtime. If your agent times out on a tool, raise its MCP tool timeout (Claude Code: MCP_TOOL_TIMEOUT; Codex: mcp_servers.gizmate.tool_timeout_sec).")
        }
    }
}

private struct MCPServerStatusCard: View {
    @ObservedObject var server: MCPServer
    let shim: URL?

    var body: some View {
        SubCard {
            HStack(alignment: .top, spacing: 12) {
                statusGlyph.frame(width: 16)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(FlowTheme.ink)
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(FlowTheme.inkSecondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
        }
    }

    private var healthy: Bool {
        if case .listening = server.state { return shim != nil }
        return false
    }

    private var statusGlyph: some View {
        Group {
            if healthy {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(FlowTheme.accent)
            } else {
                Image(systemName: "exclamationmark.circle").font(.system(size: 15)).foregroundStyle(FlowTheme.inkSecondary)
            }
        }
    }

    private var title: String {
        switch server.state {
        case .listening where shim == nil: return "Server running, shim not built"
        case .listening: return server.connectionCount == 0 ? "Ready for agents" : "Connected to \(server.connectionCount) agent\(server.connectionCount == 1 ? "" : "s")"
        case .failed: return "Server not running"
        case .stopped: return "Server stopped"
        }
    }

    private var detail: String {
        switch server.state {
        case .listening(let url) where shim == nil:
            return "Listening at \(url.path), but the gizmo shim is missing beside the app binary. Run swift build first."
        case .listening(let url):
            return "Listening at \(url.path)"
        case .failed(let reason):
            return reason
        case .stopped:
            return "Gizmate is not serving MCP."
        }
    }
}

private struct AgentHarnessRow: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge
    let harness: AgentHarness
    @State private var connecting = false
    @State private var result: String?

    var body: some View {
        let executable = bridge.agentHarnessExecutable(harness)
        let shim = bridge.mcpShimURL
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Group {
                    if executable != nil {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(FlowTheme.accent)
                    } else {
                        Circle().strokeBorder(FlowTheme.inkTertiary, lineWidth: 1.5).frame(width: 13, height: 13)
                    }
                }
                .frame(width: 16)
                Text(harness.displayName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(FlowTheme.ink)
                Spacer()
                Text(executable.map(\.path) ?? "Not installed")
                    .font(.system(size: 12))
                    .foregroundStyle(FlowTheme.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let shim {
                    SecondaryButton(title: "Copy command", minWidth: 110) {
                        copy(harness.registrationCommand(shim: shim, socket: bridge.mcpSocketOverride))
                    }
                    SecondaryButton(title: connecting ? "Connecting…" : "Connect", minWidth: 96) { connect() }
                        .disabled(connecting || executable == nil)
                }
            }
            if let result {
                Text(result)
                    .font(.system(size: 11))
                    .foregroundStyle(FlowTheme.inkSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func connect() {
        guard !connecting else { return }
        connecting = true
        result = nil
        Task { @MainActor in
            let outcome = await bridge.connectAgentHarness(harness)
            connecting = false
            switch outcome {
            case .success(let output): result = "✓ Connected. \(output)"
            case .failure(let message): result = "✕ \(message)"
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        result = "Copied. Paste it into a terminal."
    }
}

private struct OtherMCPClientsCard: View {
    let shim: URL?
    let socket: URL?
    @State private var copied = false

    var body: some View {
        SubCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Other MCP clients")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(FlowTheme.ink)
                    Spacer()
                    if let shim {
                        SecondaryButton(title: copied ? "Copied" : "Copy config", minWidth: 110) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(MCPClientConfig.json(shim: shim, socket: socket), forType: .string)
                            copied = true
                        }
                    }
                }
                Text("Claude Desktop, Cursor and any other MCP client take this server entry.")
                    .font(.system(size: 12))
                    .foregroundStyle(FlowTheme.inkSecondary)
                if let shim {
                    Text(MCPClientConfig.json(shim: shim, socket: socket))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(FlowTheme.inkSecondary)
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(FlowTheme.subtleFill))
                }
            }
        }
    }
}
