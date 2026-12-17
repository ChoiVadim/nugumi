import SwiftUI

/// The top panel's tools, one square button each, in a column inside its glass
/// on the leading side. The open one sits on a quiet fill with its icon at full
/// ink, as a Tahoe sidebar marks its selected row; the rest rest bare and take
/// a fainter fill under the pointer. A white plate here was the loudest thing
/// in the panel and made its 6pt sides read narrower than the 12pt above it
/// (Vadim, 2026-12-14).
///
/// One fill slides to the picked button, as a Tahoe segmented control's
/// selection does: the buttons share one glass, so it has a track to travel.
/// It moves on the curve the panel's height slides on, from the click's frame,
/// so the panel and the fill settle together. Under it the icons are drawn
/// bright through a mask that moves with it, so the lit glyph travels with it.
struct DockRoundTabs: View {
    let items: [DockItem]
    @ObservedObject var selection: DockPick
    var onMove: ([String]) -> Void = { _ in }
    let onPick: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Buttons dragged up and down the column into a new order (`DockReorder`).
    @StateObject private var drag = DockDrag()
    private let pitch = DockGeometry.topTabSize + DockGeometry.topTabSpacing

    var body: some View {
        let index = drag.arranged(items).firstIndex { $0.id == selection.id } ?? 0
        let size = DockGeometry.topTabSize
        // Carried with its button, or stepping aside with it.
        let plate = RoundedRectangle(cornerRadius: DockGeometry.topTabRadius, style: .continuous)
            .frame(width: size, height: size)
            .offset(y: CGFloat(index) * pitch + drag.offset(selection.id, in: items, pitch: pitch))
        ZStack(alignment: .top) {
            // Cut out where the fill is, so the open tool's glyph is drawn once and a hover fill never
            // stacks under it. A mask draws nothing and leaves every button clickable.
            column { item in
                RoundTab(item: item) { if !drag.swallowsClick { onPick(item.id) } }
                    .simultaneousGesture(drag.gesture(item.id, items: items, pitch: pitch, axis: .vertical, onMove: onMove))
            }
                .mask(alignment: .top) {
                    ZStack(alignment: .top) { Rectangle(); plate.blendMode(.destinationOut) }.compositingGroup()
                }
            plate.foregroundStyle(DockPick.fill).allowsHitTesting(false)
            column { item in icon(item).foregroundStyle(FlowTheme.ink) }
                .mask(alignment: .top) { plate }
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : .timingCurve(0.16, 0.9, 0.24, 1, duration: 0.22), value: index)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private func column<Cell: View>(_ cell: @escaping (DockItem) -> Cell) -> some View {
        VStack(spacing: DockGeometry.topTabSpacing) {
            ForEach(drag.arranged(items), id: \.id) { item in
                cell(item).frame(width: DockGeometry.topTabSize, height: DockGeometry.topTabSize)
                    .offset(y: drag.offset(item.id, in: items, pitch: pitch))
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
        let shape = RoundedRectangle(cornerRadius: DockGeometry.topTabRadius, style: .continuous)
        Button(action: onPick) {
            icon(item)
                .foregroundStyle(hovering ? FlowTheme.ink : FlowTheme.inkSecondary)
                .frame(width: DockGeometry.topTabSize, height: DockGeometry.topTabSize)
                .background(shape.fill(hovering ? DockPick.hover : .clear))
                .contentShape(shape)
        }
        .plainButton()
        .onHover { hovering = $0 }
        .help(item.title)
    }
}
