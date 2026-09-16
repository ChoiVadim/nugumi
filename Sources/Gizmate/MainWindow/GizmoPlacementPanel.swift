import GizmateToolAgentCore
import SwiftUI

/// Placement controls for a saved package. Changes to what the gizmo does go
/// through Home, where the package can be previewed and published together.
struct GizmoPlacementPanel: View {
    @EnvironmentObject private var bridge: GizmateSettingsBridge
    let manifest: GizmoManifestV2

    private var toolID: UUID { GizmoPresentation.toolID(manifest.id) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: manifest.icon ?? "sparkles")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(FlowTheme.ink)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(FlowTheme.subtleFill))
                VStack(alignment: .leading, spacing: 4) {
                    Text(manifest.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(FlowTheme.ink)
                    Text(manifest.summary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(FlowTheme.inkTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(action: bridge.closeRingSheet) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(FlowTheme.inkSecondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(FlowTheme.subtleFill))
                }
                .plainButton()
                .help("Close")
                .accessibilityLabel("Close gizmo settings")
            }
            .padding(16)
            Divider().background(FlowTheme.hairline)
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Shortcut")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(FlowTheme.inkSecondary)
                    Spacer()
                    if let shortcut = bridge.settings.toolShortcuts[toolID] {
                        KeyCap(text: shortcut.displayString)
                        SecondaryButton(title: "Change") { bridge.perform(.recordToolShortcut(toolID)) }
                        SecondaryButton(title: "Remove") { bridge.perform(.clearToolShortcut(toolID)) }
                    } else {
                        SecondaryButton(title: "Set shortcut") { bridge.perform(.recordToolShortcut(toolID)) }
                    }
                }
                HStack {
                    Text(manifest.experience == .app ? "Edge" : "Result panel")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(FlowTheme.inkSecondary)
                    Spacer()
                    if manifest.experience == .app {
                        SecondaryButton(title: "Arrange in Edges") {
                            bridge.closeRingSheet()
                            bridge.host?.presentMainWindow(section: .edges)
                        }
                    } else {
                        DockPlacementPicker(store: bridge.dock, itemID: ToolRef.generated(toolID).storageID)
                    }
                }
            }
            .padding(20)
            Divider().background(FlowTheme.hairline)
            // What a gizmo does is changed by the agent that built it; this
            // panel is placement only.
            Text("To change what it does, ask your agent for it by name.")
                .font(.system(size: 12))
                .foregroundStyle(FlowTheme.inkTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .frame(width: 640)
        .background(Color(white: 0.11))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(FlowTheme.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 24, y: 12)
    }
}
