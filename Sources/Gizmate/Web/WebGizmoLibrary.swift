import AppKit

/// The shipped tools, as folders in the app bundle (`Sources/Gizmate/WebGizmos/`).
/// Each is copied into `~/Gizmos` once and is the person's from then on: an
/// edit is theirs, and one they delete is not copied back.
enum WebGizmoLibrary {
    /// `nil` under a build that ships none.
    static var bundled: URL? { GizmateResources.bundle.url(forResource: "WebGizmos", withExtension: nil) }

    static func seed(into root: URL) {
        guard let bundled else { return }
        let fm = FileManager.default
        let record = root.appending(path: ".seeded.json")
        var seeded = (try? Data(contentsOf: record)).flatMap { try? JSONDecoder().decode(Set<String>.self, from: $0) } ?? []
        let layoutFile = root.appending(path: "layout.json")
        let hadLayout = fm.fileExists(atPath: layoutFile.path)
        var arrived: [String] = []
        let names = (try? fm.contentsOfDirectory(atPath: bundled.path)) ?? []
        for name in names where !name.hasPrefix(".") && !seeded.contains(name) {
            let target = root.appending(path: name)
            if !fm.fileExists(atPath: target.path) {
                try? fm.copyItem(at: bundled.appending(path: name), to: target)
                arrived.append(name)
            }
            seeded.insert(name)
        }
        try? JSONEncoder().encode(seeded).write(to: record, options: .atomic)
        // A tool shipped after the person's layout was made starts where the shipped
        // layout puts it: off stays off, so an update never fills their edges.
        guard hadLayout, !arrived.isEmpty,
              let shipped = try? JSONDecoder().decode(WebGizmoLayout.self, from: Data(contentsOf: bundled.appending(path: "layout.json"))),
              var mine = try? JSONDecoder().decode(WebGizmoLayout.self, from: Data(contentsOf: layoutFile)) else { return }
        let offNow = arrived.filter { shipped.off.contains($0) && !mine.off.contains($0) }
        guard !offNow.isEmpty else { return }
        mine.off += offNow
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try? encoder.encode(mine).write(to: layoutFile, options: .atomic)
    }
}

extension WebGizmos {
    /// The shipped gizmo that took over a built-in, by folder name: what its
    /// global shortcut presses once the old tools are replaced.
    static func builtInGizmoID(_ id: RingActionID) -> String {
        switch id {
        case .genZ: return "gen-z"
        case .saveNote: return "note"
        case .summarize: return "summarize-page"
        default: return id.rawValue
        }
    }

    /// The ring's slots, as `layout.json` arranges them. A ring gizmo it does
    /// not name goes in the folder holding "*", else in a gap, and when there
    /// is no gap left the last one fans out the rest.
    func ringSlots(press: @escaping (WebGizmo, String?) -> Void, dismiss: @escaping () -> Void) -> [RingItem?] {
        let front = NSWorkspace.shared.frontmostApplication
        let frontApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        let available = ringGizmos(front: frontApp)
        let byID = Dictionary(uniqueKeysWithValues: available.map { ($0.id, $0) })
        func item(_ gizmo: WebGizmo) -> RingItem {
            let image = gizmo.iconIsFrontApp ? Self.appIcon(frontApp) : gizmo.icon.image()
            let choices = ringOptions(gizmo)
            guard !choices.isEmpty else { return RingItem(label: gizmo.name, image: image) { dismiss(); press(gizmo, nil) } }
            return RingItem(label: gizmo.name, image: image, handler: { dismiss(); press(gizmo, nil) },
                            subItems: choices.map { choice in
                                let image = choice.icon.map { RingIconKind.symbol($0).image() } ?? RingTextBadge.image(choice.label)
                                return RingItem(label: choice.label, image: image) { dismiss(); press(gizmo, choice.label) }
                            }, subLayout: .fan, firesOnClick: true)
        }
        let unnamed = unnamedRingGizmos(available)
        var slots = [RingItem?](repeating: nil, count: RingLayout.slotCount)
        var restPlaced = false
        do {
            for (index, entry) in layout.ring.prefix(RingLayout.slotCount).enumerated() {
                switch entry {
                case .empty: break
                case .gizmo(let id):
                    if let gizmo = byID[id] { slots[index] = item(gizmo) }
                case .folder(let name, let icon, let ids):
                    let inside = ringGizmos(in: ids, available: available)
                    restPlaced = restPlaced || ids.contains("*")
                    guard !inside.isEmpty else { break }
                    slots[index] = RingItem(label: name, image: RingIconKind.symbol(icon).image(), handler: {},
                                            subItems: inside.map(item), subLayout: .fan)
                }
            }
        }
        let rest = restPlaced ? [] : unnamed.map(item)
        let empty = slots.indices.filter { slots[$0] == nil }
        guard !rest.isEmpty, !empty.isEmpty else { return slots }
        let direct = rest.count <= empty.count ? rest.count : empty.count - 1
        for (slot, ringItem) in zip(empty, rest.prefix(direct)) { slots[slot] = ringItem }
        if direct < rest.count, let last = empty.last {
            slots[last] = RingItem(label: "More", image: RingIconKind.symbol("square.grid.2x2").image(), handler: {},
                                   subItems: Array(rest.dropFirst(direct).prefix(RadialMenuLayoutPolicy.fanCapacity)), subLayout: .fan)
        }
        return slots
    }

    /// "*" in a folder: every ring gizmo the layout does not name, and has not taken off. Where a new one lands.
    func unnamedRingGizmos(_ available: [WebGizmo]) -> [WebGizmo] {
        available.filter { !layout.ringIDs.contains($0.id) && !layout.off.contains($0.id) }
    }

    /// What a ring folder holding `ids` fans out, in order, "*" expanded.
    func ringGizmos(in ids: [String], available: [WebGizmo]) -> [WebGizmo] {
        let byID = Dictionary(uniqueKeysWithValues: available.map { ($0.id, $0) })
        return Self.fan(ids, unnamed: unnamedRingGizmos(available).map(\.id), known: Set(byID.keys),
                        capacity: RadialMenuLayoutPolicy.fanCapacity).compactMap { byID[$0] }
    }

    /// A folder's fan: the gizmos it names, then "*" filling only the room left,
    /// so a full fan never runs buttons over each other. Those that do not fit
    /// wait off the ring.
    nonisolated static func fan(_ ids: [String], unnamed: [String], known: Set<String>, capacity: Int) -> [String] {
        var room = max(0, capacity - ids.filter { $0 != "*" && known.contains($0) }.count)
        let expanded = ids.flatMap { id -> [String] in
            guard id == "*" else { return known.contains(id) ? [id] : [] }
            defer { room = 0 }
            return Array(unnamed.prefix(room))
        }
        return Array(expanded.prefix(capacity))
    }

    /// Where a gizmo is now, in the words the Tools page shows: "Ring › More",
    /// "Right edge", "Background". Empty when it is nowhere.
    func places(of gizmo: WebGizmo) -> [String] {
        // The Tools page asks for every card on every pass (a search keystroke too), and each answer
        // sorts the ring and rebuilds three edges: kept until the next revision, which every reload
        // and every layout change makes.
        if placed.revision != revision { placed = (revision, [:]) }
        if let known = placed.places[gizmo.id] { return known }
        let out = whereIs(gizmo)
        placed.places[gizmo.id] = out
        return out
    }

    private func whereIs(_ gizmo: WebGizmo) -> [String] {
        var out: [String] = []
        if gizmo.onRing {
            let all = gizmos.values.filter(\.onRing).sorted { $0.name < $1.name }
            for entry in layout.ring {
                switch entry {
                case .gizmo(let id) where id == gizmo.id: out.append("Ring")
                case .folder(let name, _, let ids) where ringGizmos(in: ids, available: all).contains { $0.id == gizmo.id }:
                    out.append("Ring › \(name)")
                default: break
                }
            }
            if out.isEmpty, unnamedRingGizmos(all).contains(where: { $0.id == gizmo.id }) {
                // Unnamed and not off: "*" holds it, or with no "*" anywhere a free slot does.
                let starred = layout.ring.contains { $0.ids.contains("*") }
                out.append(!starred ? "Ring" : ringFanIsFull(for: gizmo) ? "Not on the ring: its folder is full" : "Ring")
            }
        }
        for edge in DockEdge.allCases where edgeIDs(edge).contains(gizmo.id) {
            out.append(["left": "Left edge", "right": "Right edge", "top": "Top edge"][edge.rawValue] ?? edge.rawValue)
        }
        if gizmo.onDesktop, runs(gizmo) { out.append("Desktop") }
        if gizmo.places.contains(.background), runs(gizmo) { out.append("Background") }
        return out
    }

    /// A ring gizmo "*" would hold but its folder has no room for: the reason it is on no ring.
    func ringFanIsFull(for gizmo: WebGizmo) -> Bool {
        let all = gizmos.values.filter(\.onRing).sorted { $0.name < $1.name }
        guard gizmo.onRing, unnamedRingGizmos(all).contains(where: { $0.id == gizmo.id }),
              let folder = layout.ring.first(where: { $0.ids.contains("*") }) else { return false }
        return !ringGizmos(in: folder.ids, available: all).contains { $0.id == gizmo.id }
    }

    private static func appIcon(_ app: NSRunningApplication?) -> NSImage {
        guard let image = app?.icon?.copy() as? NSImage else { return RingIconKind.symbol("app").image() }
        image.size = NSSize(width: 22, height: 22)
        return image
    }
}
