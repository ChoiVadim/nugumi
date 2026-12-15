import SwiftUI

/// One picture of one screen: what waits on each edge, and in what order.
/// Writes `~/Gizmos/layout.json`, as the person's agent does.
struct EdgesPage: View {
    @ObservedObject private var library = WebGizmos.shared

    var body: some View {
        let _ = library.revision
        DetailCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Edges")
                            .font(FlowTheme.title(22))
                            .foregroundStyle(FlowTheme.ink)
                        Text("Drag a gizmo onto an edge. Each edge holds several, in the order shown.")
                            .font(.system(size: 13))
                            .foregroundStyle(FlowTheme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    if let store = library.app?.dockStore {
                        VStack(alignment: .trailing, spacing: 8) {
                            DockStylePicker(store: store)
                            DockDisplaysPicker(store: store)
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 40)
                .padding(.bottom, 20)
                EdgesDiagram(library: library, dock: library.app?.dockStore ?? DockStore())
                    .padding(.horizontal, 30)
                    .padding(.bottom, 30)
            }
        }
    }
}

/// Glass or Black, for every edge at once.
private struct DockStylePicker: View {
    @ObservedObject var store: DockStore

    var body: some View {
        PillPicker(options: DockStyle.allCases,
                   selection: Binding(get: { store.style }, set: { store.setStyle($0) }),
                   label: \.displayName)
            .help("Glass: round buttons out of the side edges and panels that float. Black: flat black panels flush with the edge.")
    }
}

/// Which displays have edges. Only there with more than one attached.
private struct DockDisplaysPicker: View {
    @ObservedObject var store: DockStore
    @State private var screenCount = NSScreen.screens.count

    var body: some View {
        Group {
            if screenCount > 1 || store.displays != .all {
                Picker("", selection: Binding(get: { store.displays }, set: { store.setDisplays($0) })) {
                    ForEach(DockDisplays.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("Which displays have edges. Main is the one with the menu bar; Built-in falls back to it while the lid is closed.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screenCount = NSScreen.screens.count
        }
    }
}

/// The Edges screen, drawn as the thing it is about: one screen, a rail along
/// each edge, and the middle, which *is* "not on an edge". Its own
/// `DragGesture` rather than `.draggable`: SwiftUI's drag and drop goes
/// through the pasteboard and needs a content type declared in an Info.plist
/// a `swift run` build does not have, so every drop silently did nothing.
private struct EdgesDiagram: View {
    @ObservedObject var library: WebGizmos
    @ObservedObject var dock: DockStore

    @State private var drag: Carried?

    private struct Carried {
        let id: String
        var location: CGPoint
    }

    static let tileWidth: CGFloat = 96
    static let tileHeight = GizmoTile.height
    static let tileSpacing: CGFloat = 6
    static let railPadding: CGFloat = 10
    static let sideRailWidth: CGFloat = tileWidth + railPadding * 2
    static let topRailHeight: CGFloat = tileHeight + railPadding * 2
    static let railContentTopInset: CGFloat = 12
    static let railContentTop: CGFloat = topRailHeight + railContentTopInset
    /// Screen-ish. Without a cap the figure stops reading as a monitor.
    private static let aspect: CGFloat = 1.6
    private static let minWidth: CGFloat = 460
    private static let maxWidth: CGFloat = 620
    static let standHeight: CGFloat = 20
    private static let space = "edgesFigure"

    private func tiles(on edge: DockEdge) -> [WebGizmo] {
        library.edgeIDs(edge).compactMap { library.gizmos[$0] }
    }

    /// Every gizmo that can wait on an edge and is on none: the middle.
    private var unplaced: [WebGizmo] {
        let placed = Set(DockEdge.allCases.flatMap(library.edgeIDs))
        return library.gizmos.values
            .filter { $0.edge != nil && !placed.contains($0.id) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func edge(of id: String) -> DockEdge? {
        DockEdge.allCases.first { library.edgeIDs($0).contains(id) }
    }

    var body: some View {
        GeometryReader { geo in
            // A monitor's shape, grown to hold the longest rail and the top row,
            // then scaled to fit: a rail of many tiles no longer spills out of it.
            let rows = CGFloat(max(tiles(on: .left).count, tiles(on: .right).count, 1))
            let topRow = CGFloat(tiles(on: .top).count) * (Self.tileWidth + Self.tileSpacing) + 2 * Self.railPadding
            let width = max(min(geo.size.width, geo.size.height * Self.aspect, Self.maxWidth), Self.minWidth, topRow)
            let height = max(width / Self.aspect, Self.railContentTop + rows * (Self.tileHeight + Self.tileSpacing) + 12)
            // Below `minWidth` the rails would eat the middle, so it scales instead.
            let fit = min(1, geo.size.width / width, geo.size.height / (height + Self.standHeight))
            VStack(spacing: 0) {
                figure(size: CGSize(width: width, height: height))
                    .frame(width: width, height: height)
                    .coordinateSpace(name: Self.space)
                stand
            }
            .scaleEffect(fit)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// A neck and a foot: what makes the rectangle read as a monitor.
    private var stand: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.white.opacity(0.06)).frame(width: 74, height: 14)
            Capsule().fill(Color.white.opacity(0.08)).frame(width: 150, height: 6)
        }
        .frame(height: Self.standHeight, alignment: .top)
    }

    private func figure(size: CGSize) -> some View {
        let landing = drag.flatMap { zone(at: $0.location, in: size) }
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                topRail(size: size, landing: landing)
                HStack(spacing: 0) {
                    sideRail(.left, size: size, landing: landing)
                    centerWell(size: size, highlighted: landing == .middle)
                    sideRail(.right, size: size, landing: landing)
                }
            }
            if let drag, let gizmo = library.gizmos[drag.id] {
                GizmoTile(gizmo: gizmo)
                    .frame(width: Self.tileWidth)
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
                    .position(drag.location)
                    .allowsHitTesting(false)
            }
        }
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(FlowTheme.hairline, lineWidth: 1))
        .animation(.easeOut(duration: 0.12), value: landing)
    }

    private func band(_ highlighted: Bool) -> some View {
        Rectangle().fill(highlighted ? FlowTheme.accentSoft : Color.clear)
    }

    /// Left to right is the order of the top panel's round buttons: the first
    /// half beside its left side, the rest beside its right.
    private func topRail(size: CGSize, landing: Zone?) -> some View {
        let items = tiles(on: .top)
        let index: Int? = {
            guard case .edge(.top, let index) = landing else { return nil }
            return index
        }()
        return HStack(spacing: Self.tileSpacing) {
            ForEach(items, id: \.id) { tile($0, size: size).frame(width: Self.tileWidth) }
            if items.isEmpty, drag != nil {
                slotOutline.frame(width: Self.tileWidth, height: Self.tileHeight)
            }
        }
        .padding(.horizontal, Self.railPadding)
        .frame(height: Self.topRailHeight)
        .frame(maxWidth: .infinity)
        .background(band(index != nil))
        .overlay(alignment: .leading) {
            if let index, !items.isEmpty {
                Capsule()
                    .fill(FlowTheme.ink.opacity(0.8))
                    .frame(width: 2, height: Self.tileHeight)
                    .offset(x: Self.topRowStart(width: size.width, count: items.count)
                        + CGFloat(index) * (Self.tileWidth + Self.tileSpacing) - Self.tileSpacing / 2)
            }
        }
    }

    /// Top to bottom is tab order.
    private func sideRail(_ edge: DockEdge, size: CGSize, landing: Zone?) -> some View {
        let items = tiles(on: edge)
        let index: Int? = {
            guard case .edge(let landed, let index) = landing, landed == edge else { return nil }
            return index
        }()
        return VStack(spacing: Self.tileSpacing) {
            ForEach(items, id: \.id) { tile($0, size: size) }
            if items.isEmpty, drag != nil {
                slotOutline.frame(height: Self.tileHeight)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Self.railPadding)
        .padding(.vertical, 12)
        .frame(width: Self.sideRailWidth)
        .frame(maxHeight: .infinity)
        .background(band(index != nil))
        .overlay(alignment: .top) {
            // An overlay, not a row: a bar in the stack would push the tiles
            // the pointer is measured against and make the landing flicker.
            if let index, !items.isEmpty {
                Capsule()
                    .fill(FlowTheme.ink.opacity(0.8))
                    .frame(height: 2)
                    .padding(.horizontal, Self.railPadding)
                    .offset(y: Self.railContentTopInset + CGFloat(index) * (Self.tileHeight + Self.tileSpacing) - Self.tileSpacing / 2)
            }
        }
    }

    /// Shown only while a tile is in flight: nothing dragged, nothing asked.
    private var slotOutline: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            .foregroundStyle(FlowTheme.hairline)
    }

    /// Not a fourth place but the absence of the other three: landing here
    /// takes a gizmo off the edges (`off` in layout.json).
    private func centerWell(size: CGSize, highlighted: Bool) -> some View {
        Group {
            if unplaced.isEmpty {
                Text("Nothing off an edge")
                    .font(.system(size: 11.5))
                    .foregroundStyle(FlowTheme.inkTertiary.opacity(0.55))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // ponytail: no ScrollView; the middle fits about a dozen tiles.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.tileWidth, maximum: Self.tileWidth), spacing: 10, alignment: .leading)],
                          spacing: 10) {
                    ForEach(unplaced, id: \.id) { tile($0, size: size) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(highlighted ? FlowTheme.accentSoft : Color.clear))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .foregroundStyle(FlowTheme.hairline)
        )
        .padding(10)
    }

    // MARK: Dragging

    private func tile(_ gizmo: WebGizmo, size: CGSize) -> some View {
        GizmoTile(gizmo: gizmo)
            .overlay(alignment: .topTrailing) { pin(gizmo) }
            .opacity(drag?.id == gizmo.id ? 0.25 : 1)
            .cursor(.openHand)
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
                    .onChanged { drag = Carried(id: gizmo.id, location: $0.location) }
                    .onEnded { _ in land(in: size) }
            )
    }

    /// Whether this gizmo's dock stays open or closes when the pointer leaves.
    /// Only on an edge: a tile in the middle has no dock to close.
    @ViewBuilder
    private func pin(_ gizmo: WebGizmo) -> some View {
        if let edge = edge(of: gizmo.id) {
            let id = WebGizmos.dockID(gizmo.id)
            let pinned = dock.dismissal(of: id, on: edge) == .pinned
            Button {
                dock.setDismissal(pinned ? .autoHide : .pinned, of: id, on: edge)
            } label: {
                Image(systemName: pinned ? "pin.fill" : "pin.slash")
                    .font(.system(size: 9))
                    .foregroundStyle(pinned ? FlowTheme.ink : FlowTheme.inkTertiary.opacity(0.6))
                    .frame(width: 18, height: 16)
                    .contentShape(Rectangle())
            }
            .plainButton()
            .help(pinned ? "Stays open until you close it." : "Closes when the pointer leaves.")
        }
    }

    /// Let go: the last reported location decides, the same one the highlight showed.
    private func land(in size: CGSize) {
        guard let carried = drag else { return }
        drag = nil
        guard let zone = zone(at: carried.location, in: size) else { return }
        var layout = library.layout
        // Every edge written out in full, so the order on screen is the order on disk.
        for each in DockEdge.allCases { layout.setIDs(library.edgeIDs(each).filter { $0 != carried.id }, on: each) }
        switch zone {
        case .middle:
            if !layout.off.contains(carried.id) { layout.off.append(carried.id) }
        case .edge(let edge, let index):
            var ids = layout.ids(on: edge)
            // `index` counts tiles as drawn, with the carried one still among them.
            let drawn = library.edgeIDs(edge)
            let before = drawn.prefix(index).filter { $0 != carried.id }.count
            ids.insert(carried.id, at: min(before, ids.count))
            layout.setIDs(ids, on: edge)
            layout.off.removeAll { $0 == carried.id }
        }
        library.updateLayout(layout)
    }

    private func zone(at point: CGPoint, in size: CGSize) -> Zone? {
        Self.zone(at: point, in: size, topCount: tiles(on: .top).count,
                  leftCount: tiles(on: .left).count, rightCount: tiles(on: .right).count)
    }
}

extension EdgesDiagram {
    /// Where a point on the figure lands. `index` counts drawn tiles on that
    /// rail, 0 meaning "before the first".
    enum Zone: Equatable {
        case edge(DockEdge, Int)
        case middle
    }

    static func zone(at point: CGPoint, in size: CGSize, topCount: Int, leftCount: Int, rightCount: Int) -> Zone? {
        guard size.width > 0, size.height > 0,
              (0...size.width).contains(point.x), (0...size.height).contains(point.y)
        else { return nil }
        if point.y < topRailHeight {
            let raw = (point.x - topRowStart(width: size.width, count: topCount)) / (tileWidth + tileSpacing)
            return .edge(.top, min(max(Int(raw.rounded()), 0), topCount))
        }
        if point.x < sideRailWidth { return .edge(.left, slot(at: point.y, count: leftCount)) }
        if point.x > size.width - sideRailWidth { return .edge(.right, slot(at: point.y, count: rightCount)) }
        return .middle
    }

    /// Where the top rail's centred row of tiles begins.
    static func topRowStart(width: CGFloat, count: Int) -> CGFloat {
        let row = CGFloat(count) * tileWidth + CGFloat(max(count - 1, 0)) * tileSpacing
        return (width - row) / 2
    }

    /// Rounding, not truncating: the top half of a tile means "in front of
    /// it", the bottom half "behind it", so the end of a rail is reachable.
    private static func slot(at y: CGFloat, count: Int) -> Int {
        let raw = (y - railContentTop) / (tileHeight + tileSpacing)
        return min(max(Int(raw.rounded()), 0), count)
    }
}
