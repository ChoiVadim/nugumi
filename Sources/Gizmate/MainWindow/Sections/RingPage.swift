import AppKit
import SwiftUI

/// The ring and nothing else: no list, no scroll view. The diagram shrinks to
/// whatever room the window leaves it, so the whole ring is always on screen.
/// Every change is written to `~/Gizmos/layout.json`, the file the person's
/// agent edits too, and the page redraws on every change to it, whoever made it.
struct RingPage: View {
    @ObservedObject private var library = WebGizmos.shared
    @State private var sheet: Sheet?

    private enum Sheet: Equatable { case slot(Int), folder(Int), fanPlace(Int) }

    private var slots: [WebGizmoLayout.RingEntry] {
        let ring = library.layout.ring
        return (0..<RingLayout.slotCount).map { $0 < ring.count ? ring[$0] : .empty }
    }

    /// Every ring gizmo, whatever app it shows in.
    private var ringGizmos: [WebGizmo] {
        library.gizmos.values.filter(\.onRing)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let _ = library.revision
        DetailCard {
            VStack(alignment: .leading, spacing: 0) {
                header
                RingDiagram(
                    slots: slots,
                    gizmos: library.gizmos,
                    contents: { library.ringGizmos(in: $0, available: ringGizmos) },
                    onPick: { sheet = .slot($0) },
                    onEditFolder: { sheet = .folder($0) },
                    onPickFanPlace: { sheet = .fanPlace($0) },
                    onClear: clear,
                    onMove: move
                )
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .overlay { if let sheet { overlay(sheet) } }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Ring")
                    .font(FlowTheme.serif(30))
                    .foregroundStyle(FlowTheme.ink)
                Text("Click a slot to change it. Drag a button to move it.")
                    .font(.system(size: 14))
                    .foregroundStyle(FlowTheme.inkSecondary)
            }
            Spacer(minLength: 12)
            ResetDiscButton(accessibilityTitle: "Reset ring to defaults", action: reset)
                .padding(.top, 6)
        }
        .padding(.horizontal, 38)
        .padding(.top, 38)
        .padding(.bottom, 20)
    }

    @ViewBuilder
    private func overlay(_ sheet: Sheet) -> some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { self.sheet = nil }
            switch sheet {
            case .slot(let index):
                RingPickerPanel(current: slots[index], gizmos: ringGizmos, onRing: library.layout.ringIDs, onClose: { self.sheet = nil }) { entry in
                    set(index, entry)
                    // A new folder opens straight into its own settings.
                    if case .folder = entry { self.sheet = .folder(index) } else { self.sheet = nil }
                }
            case .fanPlace(let index):
                RingPickerPanel(current: .empty, gizmos: ringGizmos, onRing: library.layout.ringIDs, allowsFolder: false,
                                onClose: { self.sheet = nil }) { entry in
                    if case .gizmo(let id) = entry {
                        var layout = library.layout
                        layout.addToFolder(id, at: index, slotCount: RingLayout.slotCount)
                        library.updateLayout(layout)
                    }
                    self.sheet = nil
                }
            case .folder(let index):
                if case .folder(let name, let icon, let items) = slots[index] {
                    RingFolderPanel(name: name, icon: icon, items: items, gizmos: ringGizmos,
                                    onRemove: { self.sheet = nil; clear(index) },
                                    onClose: { self.sheet = nil }) { entry in
                        set(index, entry)
                        self.sheet = nil
                    }
                }
            }
        }
        .onExitCommand { self.sheet = nil }
    }

    private func set(_ index: Int, _ entry: WebGizmoLayout.RingEntry) {
        var layout = library.layout
        // A gizmo leaving the ring is taken off; its edge, written out, keeps it.
        for edge in DockEdge.allCases { layout.setIDs(library.edgeIDs(edge), on: edge) }
        layout.setRing(entry, at: index, slotCount: RingLayout.slotCount)
        library.updateLayout(layout)
    }

    private func move(_ from: WebGizmoLayout.RingSpot, _ to: WebGizmoLayout.RingSpot) {
        var layout = library.layout
        layout.moveOnRing(from: from, to: to, unnamed: library.unnamedRingGizmos(ringGizmos).map(\.id), slotCount: RingLayout.slotCount)
        library.updateLayout(layout)
    }

    /// Clearing a folder takes everything in it off the ring, so it asks first.
    private func clear(_ index: Int) {
        guard case .folder(let name, _, let items) = slots[index], !items.isEmpty else { return set(index, .empty) }
        Task { @MainActor in
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Remove “\(name)”?"
            alert.informativeText = "The gizmos in it leave the ring. They stay in ~/Gizmos, and any slot can take them back."
            alert.addButton(withTitle: "Remove")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard await alert.run() == .alertFirstButtonReturn else { return }
            set(index, .empty)
        }
    }

    /// The shipped arrangement of the ring; the edges stay as they are.
    private func reset() {
        guard let url = WebGizmoLibrary.bundled?.appending(path: "layout.json"),
              let data = try? Data(contentsOf: url),
              let shipped = try? JSONDecoder().decode(WebGizmoLayout.self, from: data)
        else { return }
        var layout = library.layout
        layout.ring = shipped.ring
        layout.off.removeAll(where: layout.ringIDs.contains)
        library.updateLayout(layout)
    }
}

// MARK: - Diagram

/// The ring, drawn from the same geometry the live one uses
/// (`RadialMenuLayoutPolicy`), so slot *i* sits where button *i* sits and each
/// label bubble hangs off the side it hangs off on screen. A folder fans out
/// on hover exactly as it does under the pointer (`subClusterCenters`), and a
/// button can be carried into a fan, out of one, or along it.
private struct RingDiagram: View {
    typealias Spot = WebGizmoLayout.RingSpot

    let slots: [WebGizmoLayout.RingEntry]
    let gizmos: [String: WebGizmo]
    /// What a folder holding these ids fans out, "*" expanded.
    let contents: ([String]) -> [WebGizmo]
    let onPick: (Int) -> Void
    let onEditFolder: (Int) -> Void
    /// An empty place in a folder's fan was clicked: choose a gizmo for it.
    let onPickFanPlace: (Int) -> Void
    let onClear: (Int) -> Void
    let onMove: (Spot, Spot) -> Void

    /// The folder whose fan is out. Hovering it opens it and keeps it open,
    /// the sticky behaviour the live ring has.
    @State private var openFolder: Int?
    @State private var drag: Carried?
    /// Counts down to opening the folder a carried gizmo is resting on.
    @State private var springLoad: Task<Void, Never>?

    private struct Carried: Equatable {
        let origin: Spot
        var translation: CGSize = .zero
        var target: Spot?
    }

    private struct FanItem: Identifiable {
        /// nil: the open place at the end of the fan, while a gizmo from
        /// outside it is carried.
        let gizmo: WebGizmo?
        let position: Int
        let center: CGPoint
        let parent: CGPoint
        var id: String { gizmo?.id ?? "+" }
    }

    /// The live ring is drawn at 1.0; the diagram runs larger so the label
    /// bubbles have room outside the circles.
    private static let scale: CGFloat = 1.4
    private static let sideLabelRoom = RingDisc.bubbleMaxWidth + RadialMenuLayoutPolicy.bubbleGap
    private static let stackedLabelRoom = RingDisc.bubbleHeight + RadialMenuLayoutPolicy.bubbleGap
    /// Without a ceiling a maximised window turns the ring into dinner plates.
    private static let maxButtonDiameter: CGFloat = 72
    private static let centers = RadialMenuLayoutPolicy.buttonCenters(count: RingLayout.slotCount)

    private var radius: CGFloat { RadialMenuLayoutPolicy.ringRadius * Self.scale }
    private var disc: CGFloat { RadialMenuLayoutPolicy.buttonDiameter * Self.scale }

    /// Sized for the fan a folder can open, not for whether one is open now,
    /// so the ring never rescales under the pointer.
    private var naturalSize: CGSize {
        let hasFolder = slots.contains { if case .folder = $0 { true } else { false } }
        let orbit = hasFolder ? RadialMenuLayoutPolicy.outerRingRadius : RadialMenuLayoutPolicy.ringRadius
        let reach = orbit * Self.scale + disc / 2
        return CGSize(width: (reach + Self.sideLabelRoom) * 2, height: (reach + Self.stackedLabelRoom) * 2)
    }

    var body: some View {
        GeometryReader { geo in
            let natural = naturalSize
            let fit = min(geo.size.width / natural.width, geo.size.height / natural.height, Self.maxButtonDiameter / disc)
            diagram(fit: fit)
                .frame(width: natural.width, height: natural.height)
                .scaleEffect(fit)
                .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func diagram(fit: CGFloat) -> some View {
        let fan = fan
        return ZStack {
            Circle()
                .stroke(FlowTheme.hairline, lineWidth: 1)
                .frame(width: radius * 2, height: radius * 2)
            hub
            if let drag, let home = center(of: drag.origin, in: fan) {
                Circle()
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(FlowTheme.hairline)
                    .frame(width: disc, height: disc)
                    .offset(x: drawn(home).x, y: drawn(home).y)
            }
            ForEach(slots.indices, id: \.self) { index in
                rootDisc(index, fit: fit)
                    .offset(offset(Self.centers[index], carried: drag?.origin == .slot(index)))
                    .zIndex(drag?.origin == .slot(index) ? 100 : 0)
            }
            ForEach(fan) { item in
                fanDisc(item, fit: fit)
                    .offset(offset(item.center, carried: openFolder.map { drag?.origin == .fan($0, item.position) } ?? false))
                    .zIndex(openFolder.map { drag?.origin == .fan($0, item.position) } ?? false ? 100 : 1)
                    .transition(entrance(for: item))
            }
        }
        // Scoped to the buttons: the ring stays put while a fan springs out.
        // Curve and duration match the live ring's own reveal.
        .animation(.timingCurve(0.34, 1.45, 0.5, 1, duration: 0.22), value: openFolder)
        .onChange(of: drag?.target) { _, target in spring(target) }
    }

    /// Geometry is computed in AppKit space (y up); SwiftUI offsets run y down.
    private func drawn(_ center: CGPoint) -> CGPoint {
        CGPoint(x: center.x * Self.scale, y: -center.y * Self.scale)
    }

    private func offset(_ center: CGPoint, carried: Bool) -> CGSize {
        let point = drawn(center)
        let moved = carried ? drag?.translation ?? .zero : .zero
        return CGSize(width: point.x + moved.width, height: point.y + moved.height)
    }

    private func center(of spot: Spot, in fan: [FanItem]) -> CGPoint? {
        switch spot {
        case .slot(let index): return Self.centers[index]
        case .fan(_, let position): return fan.first { $0.position == position }?.center
        }
    }

    /// The open folder's fan: its gizmos where the live ring puts them, then
    /// its empty places on round to the fan's capacity, each one a place to
    /// click a gizmo into or drop one on.
    private var fan: [FanItem] {
        guard let openFolder, case .folder(_, _, let ids) = slots[openFolder] else { return [] }
        let parent = Self.centers[openFolder]
        let inside = contents(ids)
        let free = max(0, RadialMenuLayoutPolicy.fanCapacity - inside.count)
        let shown: [WebGizmo?] = inside.map { $0 } + Array(repeating: nil, count: free)
        let centers = RadialMenuLayoutPolicy.subClusterCenters(parentOffset: parent, count: inside.count, trailing: free)
        return zip(shown, centers).enumerated().map { FanItem(gizmo: $1.0, position: $0, center: $1.1, parent: parent) }
    }

    private func entrance(for item: FanItem) -> AnyTransition {
        let delta = CGSize(width: (item.parent.x - item.center.x) * Self.scale, height: -(item.parent.y - item.center.y) * Self.scale)
        return .modifier(active: OrbitEntrance(delta: delta, parked: true), identity: OrbitEntrance(delta: delta, parked: false))
    }

    private func face(_ entry: WebGizmoLayout.RingEntry) -> RingDisc.Face? {
        switch entry {
        case .empty: return nil
        // A slot naming a gizmo that no longer loads reads as empty, not broken.
        case .gizmo(let id): return gizmos[id].map(RingDisc.Face.init)
        case .folder(let name, let icon, let ids): return RingDisc.Face(label: name, icon: .symbol(icon), folderCount: contents(ids).count)
        }
    }

    private func rootDisc(_ index: Int, fit: CGFloat) -> some View {
        let entry = slots[index]
        let face = face(entry)
        let isFolder: Bool = { if case .folder = entry { true } else { false } }()
        return RingDisc(
            face: face,
            diameter: disc,
            placement: RadialMenuLayoutPolicy.labelPlacement(for: Self.centers[index]),
            // Two rings of bubbles at once overlap into noise: an open fan names its own.
            showsLabel: openFolder == nil,
            action: { isFolder ? onEditFolder(index) : onPick(index) },
            clearAction: { onClear(index) },
            onHover: { hovering in
                // Frozen while a disc is in flight.
                guard drag == nil, hovering else { return }
                openFolder = isFolder ? index : nil
            },
            onDragChanged: face == nil ? nil : { carry(.slot(index), translation: $0, fit: fit) },
            onDragEnded: drop,
            isDragging: drag?.origin == .slot(index),
            isDropTarget: drag?.target == .slot(index)
        )
    }

    private func fanDisc(_ item: FanItem, fit: CGFloat) -> some View {
        let folder = openFolder ?? 0
        let spot = Spot.fan(folder, item.position)
        return RingDisc(
            face: item.gizmo.map(RingDisc.Face.init),
            diameter: disc,
            placement: RadialMenuLayoutPolicy.labelPlacement(for: item.center),
            showsLabel: drag == nil,
            action: { item.gizmo == nil ? onPickFanPlace(folder) : onEditFolder(folder) },
            onDragChanged: item.gizmo == nil ? nil : { carry(spot, translation: $0, fit: fit) },
            onDragEnded: drop,
            isDragging: drag?.origin == spot,
            isDropTarget: drag?.target == spot
        )
    }

    /// Reaching the center closes the fan, as it does in the ring.
    private var hub: some View {
        Image(systemName: "xmark")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(FlowTheme.inkTertiary)
            .frame(width: 30, height: 30)
            .background(Circle().fill(Color.white.opacity(0.07)))
            .onHover { if $0, drag == nil { openFolder = nil } }
    }

    // MARK: Dragging

    /// `translation` arrives in screen points; the window's fit comes back out of it.
    private func carry(_ origin: Spot, translation: CGSize, fit: CGFloat) {
        var state = drag?.origin == origin ? drag! : Carried(origin: origin)
        state.translation = CGSize(width: translation.width / fit, height: translation.height / fit)
        let fan = fan
        guard let home = center(of: origin, in: fan) else { return }
        let point = CGPoint(x: drawn(home).x + state.translation.width, y: drawn(home).y + state.translation.height)
        var candidates = Self.centers.indices.map { (Spot.slot($0), Self.centers[$0]) }
        if let openFolder, canEnterFan(origin) {
            candidates += fan.map { (Spot.fan(openFolder, $0.position), $0.center) }
        }
        state.target = candidates
            .filter { $0.0 != origin }
            .map { ($0.0, hypot(drawn($0.1).x - point.x, drawn($0.1).y - point.y)) }
            .filter { $0.1 <= disc * 0.75 }
            .min { $0.1 < $1.1 }?.0
        drag = state
    }

    /// One level of folders: only a gizmo goes into a fan.
    private func canEnterFan(_ origin: Spot) -> Bool {
        guard case .slot(let index) = origin else { return true }
        if case .gizmo = slots[index] { return true }
        return false
    }

    /// Resting a carried gizmo on a folder opens its fan, so it can be put in
    /// a place there. The delay keeps a disc merely passing over from opening it.
    private func spring(_ target: Spot?) {
        springLoad?.cancel()
        // Only a gizmo from a slot: a fan the carried button came out of stays open under it.
        guard case .slot(let origin) = drag?.origin, case .gizmo = slots[origin],
              case .slot(let index) = target, case .folder = slots[index], openFolder != index else { return }
        springLoad = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, drag?.target == target else { return }
            openFolder = index
        }
    }

    /// Over a place it lands there; over open space it travels back home.
    private func drop() {
        springLoad?.cancel()
        guard let state = drag else { return }
        guard let target = state.target else {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { drag = nil }
            return
        }
        drag = nil
        onMove(state.origin, target)
    }
}

/// Parks a fan button on the folder it belongs to, invisible. Interpolating
/// between parked and settled is the fly-out.
private struct OrbitEntrance: ViewModifier {
    let delta: CGSize
    let parked: Bool

    func body(content: Content) -> some View {
        content
            .offset(x: parked ? delta.width : 0, y: parked ? delta.height : 0)
            .opacity(parked ? 0 : 1)
    }
}
