import Foundation

/// The ring's geometry. What sits in each slot is `~/Gizmos/layout.json`
/// (`WebGizmoLayout`); slot *i* maps to
/// `RadialMenuLayoutPolicy.buttonCenters(count: 8)[i]`.
enum RingLayout {
    /// The ring tops out at eight positions.
    static let slotCount = 8
}
