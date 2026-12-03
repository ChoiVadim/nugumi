import SwiftUI

/// A column of round buttons beside the open top panel, one per tool on the
/// top edge. The open one carries the light plate a side rail's active tab
/// does, so which tool is showing is said with a shape, not a shade.
struct DockRoundTabs: View {
    let items: [DockItem]
    let activeID: String
    let onPick: (String) -> Void

    var body: some View {
        VStack(spacing: 10) {
            ForEach(items, id: \.id) { item in
                RoundTab(item: item, isActive: item.id == activeID) { onPick(item.id) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

private struct RoundTab: View {
    let item: DockItem
    let isActive: Bool
    let onPick: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onPick) {
            Image(nsImage: item.icon.image(pointSize: 17))
                .resizable()
                .renderingMode(item.icon.isTemplate ? .template : .original)
                .scaledToFit()
                .frame(width: 19, height: 19)
                .foregroundStyle(isActive ? Color(white: 0.10) : hovering ? FlowTheme.ink : FlowTheme.inkSecondary)
                .frame(width: DockGeometry.topTabDiameter, height: DockGeometry.topTabDiameter)
                .background(Circle().fill(isActive ? Color.white.opacity(0.95) : Color.black.opacity(0.82)))
                .contentShape(Circle())
        }
        .plainButton()
        .onHover { hovering = $0 }
        .help(item.title)
    }
}
