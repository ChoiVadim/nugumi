import Combine
import Foundation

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

/// How each edge tab closes, by its item id. Absent means its edge's
/// default, so a person who never touched this writes nothing. Which tab sits
/// on which edge, in what order, is `~/Gizmos/layout.json` (`WebGizmos`).
@MainActor
final class DockStore: ObservableObject {
    @Published private(set) var dismissals: [String: DockDismissal] = [:]
    var onChange: (() -> Void)?

    static let dismissalsDefaultsKey = "com.gizmate.app.dock.pinned.v2"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let raw = defaults.dictionary(forKey: Self.dismissalsDefaultsKey) as? [String: String] ?? [:]
        dismissals = raw.compactMapValues(DockDismissal.init(rawValue:))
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
