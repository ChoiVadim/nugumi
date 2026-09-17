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

    private static let height: CGFloat = 26
    /// Room above the highest and below the lowest point, so the curve's
    /// stroke and the dot at its end are never cut by the frame.
    private static let inset: CGFloat = 3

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

    /// A smoothed curve over a fill that fades to nothing, with a dot at its
    /// last point: sixty one-second samples joined by straight segments over
    /// a flat grey block read as a mountain range, and the dot says which
    /// end is now.
    var body: some View {
        GeometryReader { geometry in
            let points = points(in: geometry.size)
            ZStack {
                filled(points, height: geometry.size.height)
                    .fill(LinearGradient(colors: [FlowTheme.ink.opacity(0.28), FlowTheme.ink.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                line(points)
                    .stroke(FlowTheme.ink.opacity(0.85), style: .init(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                if let last = points.last {
                    Circle()
                        .fill(FlowTheme.ink)
                        .frame(width: 5, height: 5)
                        .position(last)
                }
            }
        }
        .frame(height: Self.height)
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard values.count > 1 else { return [] }
        let lowest = values.min() ?? 0
        let highest = values.max() ?? 0
        let span = highest - lowest
        let step = (size.width - Self.inset) / CGFloat(values.count - 1)
        let drawable = size.height - Self.inset * 2
        return values.enumerated().map { index, value in
            // A zero span means every point is the same; halfway up is the
            // only honest place to put a line with no shape to it.
            let unit = span == 0 ? 0.5 : (value - lowest) / span
            return CGPoint(x: CGFloat(index) * step, y: Self.inset + drawable * (1 - unit))
        }
    }

    /// Catmull-Rom through every sample, as cubic Béziers: the curve passes
    /// through each point rather than beside it, so a spike is still a spike.
    private func curve(_ points: [CGPoint], into path: inout Path) {
        guard points.count > 1 else { return }
        for index in 0..<(points.count - 1) {
            let previous = points[max(index - 1, 0)]
            let current = points[index]
            let next = points[index + 1]
            let after = points[min(index + 2, points.count - 1)]
            let control1 = CGPoint(x: current.x + (next.x - previous.x) / 6, y: current.y + (next.y - previous.y) / 6)
            let control2 = CGPoint(x: next.x - (after.x - current.x) / 6, y: next.y - (after.y - current.y) / 6)
            path.addCurve(to: next, control1: control1, control2: control2)
        }
    }

    private func line(_ points: [CGPoint]) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            curve(points, into: &path)
        }
    }

    private func filled(_ points: [CGPoint], height: CGFloat) -> Path {
        Path { path in
            guard let first = points.first, let last = points.last else { return }
            path.move(to: CGPoint(x: first.x, y: height))
            path.addLine(to: first)
            curve(points, into: &path)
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
                // Lit towards its end rather than one flat grey, so a full
                // bar reads as a level reached and not as a second track.
                Capsule()
                    .fill(LinearGradient(colors: [FlowTheme.ink.opacity(0.45), FlowTheme.ink.opacity(0.85)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: geometry.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: Self.height)
    }
}
