import SwiftUI

/// The top panel's tools, one square button each, in a column inside its glass
/// on the leading side. The open one carries the light plate a side rail's
/// active tab does; the rest rest bare and take a faint fill under the pointer.
struct DockRoundTabs: View {
    let items: [DockItem]
    let activeID: String
    let onPick: (String) -> Void

    var body: some View {
        VStack(spacing: DockGeometry.topTabSpacing) {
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
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: onPick) {
            Image(nsImage: item.icon.image(pointSize: 15))
                .resizable()
                .renderingMode(item.icon.isTemplate ? .template : .original)
                .scaledToFit()
                .frame(width: 16, height: 16)
                .foregroundStyle(isActive ? Color(white: 0.10) : hovering ? FlowTheme.ink : FlowTheme.inkSecondary)
                .frame(width: DockGeometry.topTabSize, height: DockGeometry.topTabSize)
                .background(shape.fill(isActive ? Color.white.opacity(0.95) : hovering ? Color.white.opacity(0.10) : .clear))
                .contentShape(shape)
        }
        .plainButton()
        .onHover { hovering = $0 }
        .help(item.title)
    }
}
