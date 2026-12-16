import AppKit

/// A gizmo is a folder of ordinary web code: `~/Gizmos/<id>/gizmo.json` says
/// where it lives, `index.html` is the tool, and `window.gizmate`
/// (WebGizmoBridge) is the Mac. The shipped tools are folders of the same
/// kind (`Sources/Gizmate/WebGizmos/`), seeded once and then the person's.
struct WebGizmo: Equatable {
    enum Place: String, CaseIterable { case ring, left, right, top, background, desktop }

    /// One choice in the fan around a ring button: `"Week"`, or `{ "label": "Work", "icon": "briefcase" }`.
    struct Option: Codable, Equatable {
        let label: String
        var icon: String?

        init(label: String, icon: String? = nil) { self.label = label; self.icon = icon }

        init(from decoder: Decoder) throws {
            if let label = try? decoder.singleValueContainer().decode(String.self) { self.init(label: label); return }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.init(label: try container.decode(String.self, forKey: .label), icon: try container.decodeIfPresent(String.self, forKey: .icon))
        }

        init?(any value: Any) {
            if let label = value as? String { self.init(label: label) }
            else if let object = value as? [String: Any], let label = object["label"] as? String { self.init(label: label, icon: object["icon"] as? String) }
            else { return nil }
        }
    }

    let id: String
    let folder: URL
    let name: String
    /// What it does, in a sentence or two for someone who has never seen it (`"description"`); the Tools page shows it.
    var summary = ""
    let icon: RingIconKind
    /// `"icon": "frontApp"`: the ring button wears the icon of the app the person is in.
    let iconIsFrontApp: Bool
    let places: Set<Place>
    /// A ring press of a gizmo with no edge: false runs the page hidden.
    let window: Bool
    let size: NSSize
    /// A fan of choices around its ring button; the pick is `gizmate.option`.
    let options: [Option]
    /// Bundle IDs the ring button shows in; empty is everywhere.
    let apps: [String]
    /// False: a desktop gizmo with no glass behind it, only what the page draws (a character).
    var glass = true
    /// Web pages the ring button shows on (a host, or host/path with *); empty is everywhere.
    var sites: [String] = []
    /// File types its Finder Quick Action takes (["*"]: any file); empty is none (`FinderActions`).
    var finder: [String] = []
    /// The connections it calls (`"needs": ["treg"]`): switching it on asks for a missing one's key.
    var needs: [String] = []
    /// Whether its code mentions `selection` at all. A press waits for the selection read
    /// (an AX read, then a ⌘C polled for up to half a second) only for a gizmo that can use it.
    var readsSelection = true

    /// Whether `sites` lets the button show on a page at `url` (nil: not a browser, or its address unknown).
    func showsOn(_ url: URL?) -> Bool {
        guard !sites.isEmpty else { return true }
        guard let url, let host = url.host()?.lowercased() else { return false }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return sites.contains { site in
            let pattern = site.lowercased().replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
            guard pattern.contains("/") else { return bare == pattern || bare.hasSuffix("." + pattern) }
            return fnmatch(pattern, bare + url.path(), 0) == 0
        }
    }

    var edge: DockEdge? {
        [Place.left, .right, .top].first(where: places.contains).flatMap { DockEdge(rawValue: $0.rawValue) }
    }
    /// One page loaded for as long as Gizmate runs; a ring press is an event to it.
    var resident: Bool { edge != nil || places.contains(.background) || onDesktop }
    var onDesktop: Bool { places.contains(.desktop) }
    var onRing: Bool { places.contains(.ring) }
    var log: URL { folder.appending(path: ".gizmate/log.txt") }
    var storage: URL { folder.appending(path: ".gizmate/storage.json") }
    var optionsFile: URL { folder.appending(path: ".gizmate/options.json") }

    private struct Manifest: Decodable {
        var name: String
        var description: String?
        var icon: String?
        var place: Places
        var window: Bool?
        var size: [Double]?
        var options: [Option]?
        var apps: [String]?
        var sites: [String]?
        var finder: FinderTypes?
        var glass: Bool?
        var needs: [String]?
    }

    /// `"finder": true` (any file) or `"finder": ["pdf", "heic"]`.
    private struct FinderTypes: Decodable {
        let types: [String]
        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let all = try? value.decode(Bool.self) { types = all ? ["*"] : [] } else { types = try value.decode([String].self) }
        }
    }

    /// `"place": "ring"` or `"place": ["ring", "left"]`.
    private struct Places: Decodable {
        let values: [String]
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            values = try (try? container.decode([String].self)) ?? [container.decode(String.self)]
        }
    }

    static func load(id: String, folder: URL) throws -> WebGizmo {
        guard let data = try? Data(contentsOf: folder.appending(path: "gizmo.json")) else { throw Problem("gizmo.json is missing") }
        let raw: Manifest
        do { raw = try JSONDecoder().decode(Manifest.self, from: data) } catch { throw Problem("gizmo.json: \(error)") }
        var places = Set<Place>()
        for value in raw.place.values {
            guard let place = Place(rawValue: value) else {
                throw Problem("gizmo.json: place takes ring, left, right, top, background, desktop, or a list of them (got \"\(value)\")")
            }
            places.insert(place)
        }
        guard places.intersection([.left, .right, .top]).count <= 1 else { throw Problem("gizmo.json: a gizmo lives on one edge at most") }
        guard !(places.contains(.desktop) && places.intersection([.left, .right, .top]).count > 0) else {
            throw Problem("gizmo.json: a gizmo is on the desktop or on an edge, not both (one page cannot be in two places)")
        }
        guard !places.isEmpty else { throw Problem("gizmo.json: place is empty") }
        guard FileManager.default.fileExists(atPath: folder.appending(path: "index.html").path) else { throw Problem("index.html is missing") }
        let icon: RingIconKind
        if let name = raw.icon, ["svg", "png"].contains((name as NSString).pathExtension.lowercased()),
           FileManager.default.fileExists(atPath: folder.appending(path: name).path) {
            icon = .file(folder.appending(path: name))
        } else if let name = raw.icon, NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil {
            icon = .symbol(name)
        } else {
            icon = .symbol("sparkles")
        }
        let edge = places.contains(.top) ? NSSize(width: DockGeometry.topContentWidth, height: DockGeometry.topDefaultHeight) : DockGeometry.sideContentSize
        let ringOnly = places.isDisjoint(with: [.left, .right, .top, .background, .desktop])
        let defaultSize = ringOnly ? NSSize(width: 360, height: 280) : edge
        let size = raw.size.flatMap { $0.count == 2 ? NSSize(width: max(160, $0[0]), height: max(80, $0[1])) : nil } ?? defaultSize
        // A panel on an edge has the dock's size, whatever `size` asks (the top keeps its height):
        // the preview is drawn at it, so what the agent checks is what the person sees.
        let docked = places.contains(.top) ? NSSize(width: DockGeometry.topContentWidth, height: size.height)
            : !places.isDisjoint(with: [.left, .right]) ? DockGeometry.sideContentSize : size
        var gizmo = WebGizmo(id: id, folder: folder, name: raw.name, icon: icon, iconIsFrontApp: raw.icon == "frontApp",
                             places: places, window: raw.window ?? true, size: docked, options: raw.options ?? [], apps: raw.apps ?? [])
        gizmo.sites = raw.sites ?? []
        gizmo.finder = raw.finder?.types ?? []
        gizmo.glass = raw.glass ?? true
        gizmo.needs = raw.needs ?? []
        // A shipped tool seeded before it had one borrows the bundled copy's: ~/Gizmos is seeded only once.
        gizmo.summary = raw.description ?? WebGizmoLibrary.bundled.flatMap { bundled in
            (try? Data(contentsOf: bundled.appending(path: "\(id)/gizmo.json"))).flatMap { try? JSONDecoder().decode(Manifest.self, from: $0).description }
        } ?? ""
        gizmo.readsSelection = mentionsSelection(folder)
        return gizmo
    }

    /// `gizmate.selection()` and a `press` event's `selection` are the only ways a page gets it,
    /// so a folder whose pages and scripts never say "selection" cannot be waiting for one.
    private static func mentionsSelection(_ folder: URL) -> Bool {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        while let url = files?.nextObject() as? URL {
            if url.lastPathComponent == "node_modules" { files?.skipDescendants(); continue }
            guard ["html", "js", "mjs"].contains(url.pathExtension.lowercased()) else { continue }
            // Bytes, not text: a file that is not UTF-8 must still count.
            if let data = try? Data(contentsOf: url), data.range(of: Data("selection".utf8)) != nil { return true }
        }
        return false
    }

    struct Problem: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }
}

/// `~/Gizmos/layout.json`: the person's arrangement. Ring slots in order
/// (`null` leaves a gap, an object is a folder, `"*"` in a folder is every
/// ring gizmo the layout does not name), each edge's tabs in order, and `off`:
/// gizmos taken off the ring and the edges without being deleted. A gizmo it
/// does not name goes where its own `place` says. Written by the Ring and
/// Edges pages and by the person's agent alike.
struct WebGizmoLayout: Codable, Equatable {
    enum RingEntry: Codable, Equatable {
        case empty
        case gizmo(String)
        case folder(name: String, icon: String, items: [String])

        /// The gizmos this slot names, `"*"` included.
        var ids: [String] {
            switch self {
            case .empty: []
            case .gizmo(let id): [id]
            case .folder(_, _, let items): items
            }
        }

        /// This slot with `ids` taken out of it: a gizmo lives in one place on the ring.
        func without(_ ids: [String]) -> RingEntry {
            switch self {
            case .gizmo(let id) where ids.contains(id): .empty
            case .folder(let name, let icon, let items): .folder(name: name, icon: icon, items: items.filter { !ids.contains($0) })
            default: self
            }
        }

        private struct Folder: Codable { let folder: String; let icon: String?; let items: [String] }

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() { self = .empty }
            else if let id = try? container.decode(String.self) { self = .gizmo(id) }
            else {
                let folder = try container.decode(Folder.self)
                self = .folder(name: folder.folder, icon: folder.icon ?? "folder", items: folder.items)
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .empty: try container.encodeNil()
            case .gizmo(let id): try container.encode(id)
            case .folder(let name, let icon, let items): try container.encode(Folder(folder: name, icon: icon, items: items))
            }
        }
    }

    var ring: [RingEntry] = []
    var left: [String] = []
    var right: [String] = []
    var top: [String] = []
    var off: [String] = []
    /// Where each desktop window stands, by gizmo id (`"todo"`) or gizmo id and window name (`"pets/rex"`).
    var desktop: [String: DesktopSpot] = [:]

    /// A desktop window's frame, in points from the top-left of the main display, and whether the
    /// person keeps it over every window instead of on the desktop.
    struct DesktopSpot: Codable, Equatable {
        var x: Double, y: Double, width: Double, height: Double
        var onTop: Bool?
    }

    private enum CodingKeys: String, CodingKey { case ring, left, right, top, off, desktop }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ring = try container.decodeIfPresent([RingEntry].self, forKey: .ring) ?? []
        left = try container.decodeIfPresent([String].self, forKey: .left) ?? []
        right = try container.decodeIfPresent([String].self, forKey: .right) ?? []
        top = try container.decodeIfPresent([String].self, forKey: .top) ?? []
        off = try container.decodeIfPresent([String].self, forKey: .off) ?? []
        desktop = try container.decodeIfPresent([String: DesktopSpot].self, forKey: .desktop) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ring, forKey: .ring)
        try container.encode(left, forKey: .left)
        try container.encode(right, forKey: .right)
        try container.encode(top, forKey: .top)
        if !off.isEmpty { try container.encode(off, forKey: .off) }
        if !desktop.isEmpty { try container.encode(desktop, forKey: .desktop) }
    }

    func ids(on edge: DockEdge) -> [String] {
        switch edge { case .left: left; case .right: right; case .top: top }
    }

    mutating func setIDs(_ ids: [String], on edge: DockEdge) {
        switch edge { case .left: left = ids; case .right: right = ids; case .top: top = ids }
    }

    func names(_ id: String, onAnEdgeOtherThan edge: DockEdge) -> Bool {
        DockEdge.allCases.contains { $0 != edge && ids(on: $0).contains(id) }
    }

    /// Whether some edge's dock names the gizmo.
    func namesOnAnEdge(_ id: String) -> Bool {
        DockEdge.allCases.contains { ids(on: $0).contains(id) }
    }

    /// Every id the ring names, in a slot or a folder.
    var ringIDs: Set<String> { Set(ring.flatMap(\.ids)) }

    /// Where a ring button can be: a slot, or a position in the fan of the
    /// folder in a slot, counted as the fan is drawn (`"*"` expanded).
    enum RingSpot: Equatable {
        case slot(Int)
        case fan(Int, Int)
    }

    /// A ring button carried from one spot and let go over another. It lands
    /// where it is dropped: on a slot it takes the slot and the occupant takes
    /// its old place (a gizmo dropped on a folder goes into it instead); in a
    /// fan it ends at that position. Nothing leaves the ring, so `off` stays.
    /// `unnamed` is what `"*"` stands for now, in order.
    mutating func moveOnRing(from: RingSpot, to: RingSpot, unnamed: [String], slotCount: Int) {
        var slots = (0..<slotCount).map { $0 < ring.count ? ring[$0] : .empty }
        func drawn(_ slot: Int) -> [String] { slots[slot].ids.flatMap { $0 == "*" ? unnamed : [$0] } }
        func insert(_ id: String, into slot: Int, at position: Int) {
            guard case .folder(let name, let icon, var items) = slots[slot] else { return }
            items.removeAll { $0 == id }
            var shown = 0
            var index = items.count
            for (i, each) in items.enumerated() {
                if shown >= position { index = i; break }
                shown += each == "*" ? unnamed.filter { $0 != id }.count : 1
            }
            items.insert(id, at: index)
            slots[slot] = .folder(name: name, icon: icon, items: items)
        }

        let carried: RingEntry
        switch from {
        case .slot(let i):
            carried = slots[i]
            slots[i] = .empty
        case .fan(let folder, let position):
            guard let id = drawn(folder)[safe: position] else { return }
            carried = .gizmo(id)
            slots[folder] = slots[folder].without([id])
        }
        switch to {
        case .slot(let j):
            let occupant = slots[j]
            if case .gizmo(let id) = carried, case .folder = occupant {
                insert(id, into: j, at: .max)
            } else {
                slots[j] = carried
                switch from {
                case .slot(let i): slots[i] = occupant
                case .fan(let folder, let position):
                    if case .gizmo(let id) = occupant { insert(id, into: folder, at: position) }
                }
            }
        case .fan(let folder, let position):
            // One level of folders: a folder never goes into a fan.
            guard case .gizmo(let id) = carried else { return }
            insert(id, into: folder, at: position)
        }
        ring = slots
    }

    /// The Tools page's switch. Off takes a gizmo off the ring and every edge
    /// and puts it in `off`; on takes it out of `off`, and its own `place`
    /// brings it back (`"*"` on the ring, the end of its edge, the background).
    mutating func setOn(_ id: String, _ on: Bool, slotCount: Int) {
        guard !on else { return off.removeAll { $0 == id } }
        ring = (0..<slotCount).map { $0 < ring.count ? ring[$0] : .empty }.map { $0.without([id]) }
        for edge in DockEdge.allCases { setIDs(ids(on: edge).filter { $0 != id }, on: edge) }
        if !off.contains(id) { off.append(id) }
    }

    /// Puts a gizmo last in the folder in ring slot `slot`: out of any other
    /// place on the ring, and out of `off`.
    mutating func addToFolder(_ id: String, at slot: Int, slotCount: Int) {
        var slots = (0..<slotCount).map { $0 < ring.count ? ring[$0] : .empty }.map { $0.without([id]) }
        guard case .folder(let name, let icon, let items) = slots[slot] else { return }
        slots[slot] = .folder(name: name, icon: icon, items: items + [id])
        ring = slots
        off.removeAll { $0 == id }
    }

    /// Puts `entry` in ring slot `index`. A gizmo it names leaves any other
    /// slot, and one no slot names any more is taken off: otherwise
    /// `"*"` (or a free slot) brings it straight back and the change looks
    /// like it did nothing.
    mutating func setRing(_ entry: RingEntry, at index: Int, slotCount: Int) {
        let before = ringIDs
        var slots = (0..<slotCount).map { $0 < ring.count ? ring[$0] : .empty }.map { $0.without(entry.ids) }
        slots[index] = entry
        ring = slots
        let after = ringIDs
        off.removeAll(where: after.contains)
        off += before.subtracting(after).subtracting(["*"]).subtracting(off).sorted()
    }
}
