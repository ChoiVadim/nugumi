import SwiftUI

/// The top panel's tools, one square button each, in a column inside its glass
/// on the leading side. The open one carries the light plate a side rail's
/// active tab does; the rest rest bare and take a faint fill under the pointer.
///
/// One plate slides to the picked button, as a Tahoe segmented control's
/// selection does: the buttons share one glass, so the plate has a track to
/// travel. It moves on the curve the panel's height slides on, from the click's
/// frame, since the whole column rides that slide (it is centred on the page)
/// and two tempos read as a jump. Under it the icons are drawn dark through a
/// mask that moves with it, so a glyph is never dark on glass while the plate
/// is on its way.
struct DockRoundTabs: View {
    let items: [DockItem]
    @ObservedObject var selection: DockPick
    let onPick: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let index = items.firstIndex { $0.id == selection.id } ?? 0
        let size = DockGeometry.topTabSize
        let plate = RoundedRectangle(cornerRadius: 8, style: .continuous)
            .frame(width: size, height: size)
            .offset(y: CGFloat(index) * (size + DockGeometry.topTabSpacing))
        ZStack(alignment: .top) {
            column { item in RoundTab(item: item) { onPick(item.id) } }
            plate.foregroundStyle(Color.white.opacity(0.95)).allowsHitTesting(false)
            column { item in icon(item).foregroundStyle(Color(white: 0.10)) }
                .mask(alignment: .top) { plate }
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : .timingCurve(0.16, 0.9, 0.24, 1, duration: 0.22), value: index)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private func column<Cell: View>(_ cell: @escaping (DockItem) -> Cell) -> some View {
        VStack(spacing: DockGeometry.topTabSpacing) {
            ForEach(items, id: \.id) { item in
                cell(item).frame(width: DockGeometry.topTabSize, height: DockGeometry.topTabSize)
            }
        }
    }
}

private func icon(_ item: DockItem) -> some View {
    Image(nsImage: item.icon.image(pointSize: 15))
        .resizable()
        .renderingMode(item.icon.isTemplate ? .template : .original)
        .scaledToFit()
        .frame(width: 16, height: 16)
}

private struct RoundTab: View {
    let item: DockItem
    let onPick: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: onPick) {
            icon(item)
                .foregroundStyle(hovering ? FlowTheme.ink : FlowTheme.inkSecondary)
                .frame(width: DockGeometry.topTabSize, height: DockGeometry.topTabSize)
                .background(shape.fill(hovering ? Color.white.opacity(0.10) : .clear))
                .contentShape(shape)
        }
        .plainButton()
        .onHover { hovering = $0 }
        .help(item.title)
    }
}
