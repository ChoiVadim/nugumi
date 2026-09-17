import SwiftUI
import GizmateToolAgentCore

/// A series of numbers as a filled line, at the size a screen-edge strip can
/// spare.
///
/// Normalised to its own minimum and maximum rather than to zero: a CPU that
/// idles between 18% and 22% is a flat line against a 0–100 axis, and the
/// whole reason to draw a graph beside a number is to see the shape the number
/// alone doesn't show. A flat series gets a flat line through the middle,
/// which is honest — there is no shape to show.
///
/// It drew for the legacy `.surface` renderer for a year before a catalog
/// component reached it (DESIGN.md §21): the day the reading that needed it
/// was a gizmo rather than a built-in was the day it joined the kit.
struct KitChart: View {
    let values: [Double]

    /// Fewer than two points is not a graph, and a hundred and twenty is more
    /// than a strip on a screen edge can resolve anyway.
    static let minimumCount = 2
    static let maximumCount = 120

    private static let height: CGFloat = 22

    /// The series a `chart` view's `content` binding holds: an array of that
    /// many finite numbers and nothing else. `nil` for any other shape, and a
    /// chart handed a `nil` draws nothing at all rather than an empty frame —
    /// staging refuses the shapes it can see, and this is the rest.
    static func series(from value: GizmoValueV2?) -> [Double]? {
        guard let items = value?.arrayValue, (minimumCount...maximumCount).contains(items.count) else { return nil }
        var numbers: [Double] = []
        numbers.reserveCapacity(items.count)
        for item in items {
            guard let number = item.numberValue, number.isFinite else { return nil }
            numbers.append(number)
        }
        return numbers
    }

    var body: some View {
        GeometryReader { geometry in
            let points = points(in: geometry.size)
            ZStack {
                filled(points, height: geometry.size.height)
                    .fill(FlowTheme.ink.opacity(0.16))
                line(points)
                    .stroke(FlowTheme.ink.opacity(0.65), style: .init(lineWidth: 1.5, lineJoin: .round))
            }
        }
        .frame(height: Self.height)
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard values.count > 1 else { return [] }
        let lowest = values.min() ?? 0
        let highest = values.max() ?? 0
        let span = highest - lowest
        let step = size.width / CGFloat(values.count - 1)
        return values.enumerated().map { index, value in
            // A zero span means every point is the same; halfway up is the
            // only honest place to put a line with no shape to it.
            let unit = span == 0 ? 0.5 : (value - lowest) / span
            return CGPoint(x: CGFloat(index) * step, y: size.height * (1 - unit))
        }
    }

    private func line(_ points: [CGPoint]) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            for point in points.dropFirst() { path.addLine(to: point) }
        }
    }

    private func filled(_ points: [CGPoint], height: CGFloat) -> Path {
        Path { path in
            guard let first = points.first, let last = points.last else { return }
            path.move(to: CGPoint(x: first.x, y: height))
            path.addLine(to: first)
            for point in points.dropFirst() { path.addLine(to: point) }
            path.addLine(to: CGPoint(x: last.x, y: height))
            path.closeSubpath()
        }
    }
}

/// How full something is, as a shape rather than a shade.
///
/// The track is drawn even at zero, so an empty bar still says "this is a
/// measurement that happens to read zero" instead of looking like a row that
/// failed to load.
struct KitMeter: View {
    let fraction: Double

    private static let height: CGFloat = 6

    /// The fraction a `meter` view's `content` binding holds: a number from 0
    /// through 1. Out of range is `nil` rather than clamped, for the reason
    /// the legacy parser gave and this one keeps — a script printing 48.8
    /// meant something, and a bar pinned at full would hide that it meant it
    /// wrongly. A percent divides by a hundred in the script, where the author
    /// knows which of the two it has; no host can guess that right every time.
    static func fraction(from value: GizmoValueV2?) -> Double? {
        guard let number = value?.numberValue, number.isFinite, (0...1).contains(number) else { return nil }
        return number
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(FlowTheme.subtleFill)
                Capsule()
                    .fill(FlowTheme.ink.opacity(0.55))
                    .frame(width: geometry.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: Self.height)
    }
}
