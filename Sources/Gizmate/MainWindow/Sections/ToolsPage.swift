import SwiftUI

/// Every gizmo in ~/Gizmos, where it is now, and a switch to take it off the
/// ring and the edges or let it back. The one place a background gizmo can be
/// seen and turned on. Writes `~/Gizmos/layout.json`, as Ring and Edges do.
struct ToolsPage: View {
    @ObservedObject private var library = WebGizmos.shared

    private var gizmos: [WebGizmo] {
        library.gizmos.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let _ = library.revision
        DetailContainer(
            "Tools",
            subtitle: "Everything your agent made, and the ones Gizmate ships. Off takes a tool off the ring and the edges; it stays in ~/Gizmos.",
            accessory: SecondaryButton(title: "Show in Finder") { NSWorkspace.shared.open(library.root) }
        ) {
            SubCard {
                VStack(spacing: 14) {
                    ForEach(Array(gizmos.enumerated()), id: \.element.id) { index, gizmo in
                        if index > 0 { Divider().background(FlowTheme.hairline) }
                        row(gizmo)
                    }
                }
            }
        }
    }

    private func row(_ gizmo: WebGizmo) -> some View {
        let places = library.places(of: gizmo)
        let on = !library.layout.off.contains(gizmo.id) || !places.isEmpty
        return HStack(spacing: 12) {
            Image(nsImage: gizmo.icon.image(pointSize: 17))
                .renderingMode(gizmo.icon.isTemplate ? .template : .original)
                .foregroundStyle(on ? FlowTheme.ink : FlowTheme.inkTertiary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(gizmo.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(on ? FlowTheme.ink : FlowTheme.inkSecondary)
                Text(places.isEmpty ? "Off" : places.joined(separator: " · "))
                    .font(.system(size: 12))
                    .foregroundStyle(FlowTheme.inkSecondary)
            }
            Spacer(minLength: 12)
            Toggle("", isOn: Binding(get: { on }, set: { value in
                var layout = library.layout
                // Edges written out first, as Ring does: a default placement becomes a named one.
                for edge in DockEdge.allCases { layout.setIDs(library.edgeIDs(edge), on: edge) }
                layout.setOn(gizmo.id, value, slotCount: RingLayout.slotCount)
                library.updateLayout(layout)
            }))
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(FlowTheme.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
