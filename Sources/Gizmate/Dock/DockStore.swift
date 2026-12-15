import AppKit
import Combine

/// Which screen edge a dock hangs off.
///
/// No `bottom`: the Dock and every app's window controls already own that edge,
/// and a reveal zone there would fight both.
enum DockEdge: String, Codable, CaseIterable {
    case top
    case left
    case right

    var displayName: String {
        switch self {
        case .top: return "Top"
        case .left: return "Left"
        case .right: return "Right"
        }
    }
}

/// How a dock leaves the screen once one of its tools is open.
///
/// A property of the tool, not of the edge. It began as one per edge, which is
/// where the *defaults* still come from, but an edge holds several tools and
/// they are not all the same kind of thing: a chat you type into wants to stay
/// put, and a file shelf you glance at wants to get out of the way, even when
/// they sit on the same bezel an inch apart. Deciding this per edge forced the
/// two to agree about something they disagree about.
enum DockDismissal: String, Codable, CaseIterable {
    /// Closes when the pointer leaves, or on a click elsewhere.
    case autoHide
    /// Stays until dismissed on purpose: dragged shut by its handle, or Escape.
    case pinned

    var displayName: String {
        switch self {
        case .autoHide: return "Auto-hide"
        case .pinned: return "Pinned"
        }
    }
}

extension DockEdge {
    /// What a tool on this edge does until it is told otherwise. Still an edge
    /// question, because it is about the shape of the thing: the notch is a
    /// glance and the sides are somewhere you work.
    var defaultDismissal: DockDismissal {
        self == .top ? .autoHide : .pinned
    }
}

/// What every dock looks like. A setting rather than a choice per edge: the
/// two looks are two shapes of the same thing, and mixing them on one screen
/// reads as two apps.
enum DockStyle: String, Codable, CaseIterable {
    /// Apple's Liquid Glass, floating: round buttons fly out of a side edge,
    /// and every panel is a rounded rectangle held off the screen's edges.
    case glass
    /// Flat black, flush with the bezel and flaring into it.
    case black

    var displayName: String {
        switch self {
        case .glass: return "Glass"
        case .black: return "Black"
        }
    }
}

/// Which displays the edges live on, for someone with more than one
/// (Vorssaint's Dynamic Island asks the same). On every display by default,
/// where the pointer reaching a bezel opens that display's edge.
enum DockDisplays: String, Codable, CaseIterable {
    case all
    /// The one with the menu bar, as System Settings → Displays arranges them.
    case main
    /// The Mac's own screen; the main display while the lid is closed.
    case builtin

    var displayName: String {
        switch self {
        case .all: return "All displays"
        case .main: return "Main display"
        case .builtin: return "Built-in display"
        }
    }

    /// The one display the edges are on, or nil for every display.
    var screen: NSScreen? {
        let screens = NSScreen.screens
        switch self {
        case .all: return nil
        case .main: return screens.first
        case .builtin: return screens.first { $0.displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false } ?? screens.first
        }
    }

    func allows(_ screen: NSScreen) -> Bool {
        self.screen.map { $0.displayID == screen.displayID } ?? true
    }
}

/// How each edge tab closes, by its item id. Absent means its edge's
/// default, so a person who never touched this writes nothing. Which tab sits
/// on which edge, in what order, is `~/Gizmos/layout.json` (`WebGizmos`).
@MainActor
final class DockStore: ObservableObject {
    @Published private(set) var dismissals: [String: DockDismissal] = [:]
    @Published private(set) var style: DockStyle
    @Published private(set) var displays: DockDisplays
    var onChange: (() -> Void)?

    static let dismissalsDefaultsKey = "com.gizmate.app.dock.pinned.v2"
    static let styleDefaultsKey = "com.gizmate.app.dock.style"
    static let displaysDefaultsKey = "com.gizmate.app.dock.displays"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let raw = defaults.dictionary(forKey: Self.dismissalsDefaultsKey) as? [String: String] ?? [:]
        dismissals = raw.compactMapValues(DockDismissal.init(rawValue:))
        style = defaults.string(forKey: Self.styleDefaultsKey).flatMap(DockStyle.init(rawValue:)) ?? .glass
        displays = defaults.string(forKey: Self.displaysDefaultsKey).flatMap(DockDisplays.init(rawValue:)) ?? .all
    }

    func setDisplays(_ value: DockDisplays) {
        guard value != displays else { return }
        displays = value
        defaults.set(value.rawValue, forKey: Self.displaysDefaultsKey)
        onChange?()
    }

    func setStyle(_ value: DockStyle) {
        guard value != style else { return }
        style = value
        defaults.set(value.rawValue, forKey: Self.styleDefaultsKey)
        onChange?()
    }

    func dismissal(of id: String, on edge: DockEdge) -> DockDismissal {
        dismissals[id] ?? edge.defaultDismissal
    }

    func setDismissal(_ value: DockDismissal, of id: String, on edge: DockEdge) {
        guard dismissal(of: id, on: edge) != value else { return }
        dismissals[id] = value == edge.defaultDismissal ? nil : value
        defaults.set(dismissals.mapValues(\.rawValue), forKey: Self.dismissalsDefaultsKey)
        onChange?()
    }
}
