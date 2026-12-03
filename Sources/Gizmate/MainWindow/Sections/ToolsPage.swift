import SwiftUI

/// Every gizmo in ~/Gizmos, where it is now, and a switch to take it off the
/// ring and the edges or let it back. The one place a background gizmo can be
/// seen and turned on. Writes `~/Gizmos/layout.json`, as Ring and Edges do.
struct ToolsPage: View {
    @ObservedObject private var library = WebGizmos.shared
    @State private var kind: Kind = .all

    /// What a tool is, by where it can live. A gizmo with two places is under
    /// both (Note is a ring button and an edge tab). A new kind of place is a
    /// new case here, and the page shows it.
    enum Kind: String, CaseIterable {
        case all = "All", ring = "Ring", edges = "Edges", background = "Background"

        func holds(_ gizmo: WebGizmo) -> Bool {
            switch self {
            case .all: return true
            case .ring: return gizmo.onRing
            case .edges: return gizmo.edge != nil
            case .background: return gizmo.places.contains(.background)
            }
        }

        var about: String {
            switch self {
            case .all: return "Every tool in ~/Gizmos."
            case .ring: return "Buttons on the ring that opens under the pointer."
            case .edges: return "Tabs on the screen's edges that open into a panel."
            case .background: return "Tools that run with no window: they watch, warn or sit in the menu bar."
            }
        }
    }

    private var gizmos: [WebGizmo] {
        library.gizmos.values.filter(kind.holds)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func count(_ kind: Kind) -> Int { library.gizmos.values.filter(kind.holds).count }

    var body: some View {
        let _ = library.revision
        DetailContainer(
            "Tools",
            subtitle: "Everything your agent made, and the ones Gizmate ships. Off takes a tool off the ring and the edges; it stays in ~/Gizmos.",
            accessory: SecondaryButton(title: "Show in Finder") { NSWorkspace.shared.open(library.root) }
        ) {
            VStack(alignment: .leading, spacing: 8) {
                PillPicker(options: Kind.allCases, selection: $kind) { "\($0.rawValue) \(count($0))" }
                Text(kind.about)
                    .font(.system(size: 11))
                    .foregroundStyle(FlowTheme.inkSecondary)
            }
            SubCard {
                VStack(spacing: 14) {
                    if gizmos.isEmpty {
                        Text("No tools of this kind yet. Ask your agent on Home for one.")
                            .font(.system(size: 13))
                            .foregroundStyle(FlowTheme.inkSecondary)
                    }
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
