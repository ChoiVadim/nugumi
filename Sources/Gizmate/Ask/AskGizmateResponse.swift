import CoreGraphics
import Foundation

enum AskGizmateAnnotationType: String, Codable, Equatable {
    case ellipse
    case rect
    case arrow
    case label
}

/// One model-drawn shape over the screenshot, in normalized 0.0–1.0
/// screenshot coordinates (x left-to-right, y top-to-bottom). Flat
/// optional fields instead of a polymorphic decoder; `isValid` enforces
/// the per-type contract.
struct AskGizmateAnnotation: Codable, Equatable {
    let type: AskGizmateAnnotationType
    // ellipse/rect: center + normalized size
    let cx: Double?
    let cy: Double?
    let w: Double?
    let h: Double?
    // arrow
    let fromX: Double?
    let fromY: Double?
    let toX: Double?
    let toY: Double?
    // label
    let x: Double?
    let y: Double?
    let text: String?
    /// What to draw this shape in, as one of `AskAnnotationPalette`'s names.
    /// `nil` is the palette's default.
    ///
    /// A loose `String` rather than an enum on purpose: an unknown name has to
    /// cost the shape its colour, not its existence. As an enum, `"cyan"` from a
    /// model that never read the list would fail the whole shape's decode and
    /// `FailableDecodable` would drop it — the user would lose the circle, not
    /// just the tint. `isValid` deliberately ignores it for the same reason.
    let color: String?

    var isValid: Bool {
        switch type {
        case .ellipse, .rect:
            guard let cx, let cy, let w, let h else { return false }
            return [cx, cy, w, h].allSatisfy(\.isFinite)
                && (0...1).contains(cx) && (0...1).contains(cy)
                && w > 0 && w <= 1 && h > 0 && h <= 1
        case .arrow:
            guard let fromX, let fromY, let toX, let toY else { return false }
            let inRange = [fromX, fromY, toX, toY].allSatisfy { $0.isFinite && (0...1).contains($0) }
            // A zero-length arrow has no direction; atan2(0,0) would render a
            // meaningless right-pointing stub. ~0.001 normalized ≈ a few px.
            return inRange && hypot(toX - fromX, toY - fromY) > 0.001
        case .label:
            guard let x, let y, let text else { return false }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return x.isFinite && y.isFinite
                && (0...1).contains(x) && (0...1).contains(y)
                && !trimmed.isEmpty && trimmed.count <= 60
        }
    }
}

