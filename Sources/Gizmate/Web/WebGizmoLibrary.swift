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
        let names = (try? fm.contentsOfDirectory(atPath: bundled.path)) ?? []
        for name in names where !name.hasPrefix(".") && !seeded.contains(name) {
            let target = root.appending(path: name)
            if !fm.fileExists(atPath: target.path) {
                try? fm.copyItem(at: bundled.appending(path: name), to: target)
            }
            seeded.insert(name)
        }
        try? JSONEncoder().encode(seeded).write(to: record, options: .atomic)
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

    /// The ring's slots. With the old tools replaced, `layout.json` decides
    /// them; otherwise web gizmos take the old layout's empty slots. Either
    /// way a ring gizmo nobody placed fills a gap, and when there is no gap
    /// left the last one fans out the rest.
    func ringSlots(over base: [RingItem?], press: @escaping (WebGizmo, String?) -> Void, dismiss: @escaping () -> Void) -> [RingItem?] {
        let front = NSWorkspace.shared.frontmostApplication
        let frontApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        let available = ringGizmos(frontBundleID: frontApp?.bundleIdentifier)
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
        // "*" in a folder is every ring gizmo the layout does not name: where a new one lands.
        let unnamed = available.filter { !layout.ringIDs.contains($0.id) }
        var slots = base
        var restPlaced = false
        if replacesOldTools {
            slots = Array(repeating: nil, count: RingLayout.slotCount)
            for (index, entry) in layout.ring.prefix(RingLayout.slotCount).enumerated() {
                switch entry {
                case .empty: break
                case .gizmo(let id):
                    if let gizmo = byID[id] { slots[index] = item(gizmo) }
                case .folder(let name, let icon, let ids):
                    let inside = ids.flatMap { $0 == "*" ? unnamed : [byID[$0]].compactMap { $0 } }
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
                                   subItems: Array(rest.dropFirst(direct)), subLayout: .fan)
        }
        return slots
    }

    private static func appIcon(_ app: NSRunningApplication?) -> NSImage {
        guard let image = app?.icon?.copy() as? NSImage else { return RingIconKind.symbol("app").image() }
        image.size = NSSize(width: 22, height: 22)
        return image
    }
}
