import SwiftUI

/// A dock's buttons dragged into a new order, as a messenger's sidebar lets you (Vadim, 2026-12-17):
/// the carried button follows the pointer along its column, the others step aside, and the drop
/// writes the order to layout.json, as the Edges page's rails do. The arithmetic every look shares;
/// the Glass orbs move their discs by layer (`OrbReorder`), the SwiftUI columns through `DockDrag`.
enum DockReorder {
    /// The slot a button carried `travel` points from slot `from` lands in.
    static func target(from: Int, travel: CGFloat, pitch: CGFloat, count: Int) -> Int {
        min(max(from + Int((travel / pitch).rounded()), 0), count - 1)
    }

    /// How many slots the button at `index` steps aside while the one at `from` is over `to`.
    static func shift(_ index: Int, from: Int, to: Int) -> CGFloat {
        if from < to, index > from, index <= to { return -1 }
        if to < from, index >= to, index < from { return 1 }
        return 0
    }

    static func moved<T>(_ items: [T], from: Int, to: Int) -> [T] {
        var items = items
        items.insert(items.remove(at: from), at: to)
        return items
    }

    /// Held to the column: a button carried past its ends stops at the last slot.
    static func clamp(_ travel: CGFloat, from: Int, count: Int, pitch: CGFloat) -> CGFloat {
        min(max(travel, -CGFloat(from) * pitch), CGFloat(count - 1 - from) * pitch)
    }

    /// The press that ends a drag is not a click on the button it carried.
    static let clickAfterDrop: TimeInterval = 0.3
    static let curve = Animation.timingCurve(0.16, 0.9, 0.24, 1, duration: 0.22)
}

/// One SwiftUI column's drag. The order it drops stays here until the dock is next built from
/// layout.json, which by then says the same.
@MainActor
final class DockDrag: ObservableObject {
    @Published private var carried: String?
    @Published private var travel: CGFloat = 0
    @Published private var to = 0
    @Published private var order: [String]?
    private var from = 0
    private var endedAt = Date.distantPast

    func arranged(_ items: [DockItem]) -> [DockItem] {
        guard let order else { return items }
        return items.sorted { (order.firstIndex(of: $0.id) ?? .max) < (order.firstIndex(of: $1.id) ?? .max) }
    }

    /// How far the button for `id` is drawn off its slot, along the column.
    func offset(_ id: String?, in items: [DockItem], pitch: CGFloat) -> CGFloat {
        guard let carried, let id else { return 0 }
        if id == carried { return travel }
        guard let index = arranged(items).firstIndex(where: { $0.id == id }) else { return 0 }
        return DockReorder.shift(index, from: from, to: to) * pitch
    }

    var swallowsClick: Bool { carried != nil || -endedAt.timeIntervalSinceNow < DockReorder.clickAfterDrop }

    /// In the window's space: the button moves under the pointer, so its own space would move too.
    func gesture(_ id: String, items: [DockItem], pitch: CGFloat, axis: Axis,
                 onMove: @escaping ([String]) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { [self] value in
                let ids = arranged(items).map(\.id)
                guard ids.count > 1 else { return }
                if carried == nil {
                    guard let start = ids.firstIndex(of: id) else { return }
                    (from, to, carried) = (start, start, id)
                }
                let along = axis == .vertical ? value.translation.height : value.translation.width
                travel = DockReorder.clamp(along, from: from, count: ids.count, pitch: pitch)
                let next = DockReorder.target(from: from, travel: travel, pitch: pitch, count: ids.count)
                if next != to { withAnimation(DockReorder.curve) { to = next } }
            }
            .onEnded { [self] _ in
                guard carried != nil else { return }
                endedAt = Date()
                let next = to != from ? DockReorder.moved(arranged(items).map(\.id), from: from, to: to) : nil
                // One transaction: the slots and the offsets trade places together, so only the
                // carried button moves, settling from where it was let go.
                withAnimation(DockReorder.curve) {
                    if let next { order = next }
                    carried = nil
                    travel = 0
                }
                if let next { onMove(next) }
            }
    }
}
