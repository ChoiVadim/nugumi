import SwiftUI

// The bars and lines these two parsers guard are `KitMeter` and `KitChart`
// in `Dock/Kit/`: one drawing, shared by this legacy renderer and by the
// catalog's `meter` and `chart` components (DESIGN.md §21).

/// How full something is, read off one of a row's values.
///
/// Two accepted spellings and no third. A script's author is a model, and the
/// question "does 48.8 mean a fraction or a percent" has no answer a host can
/// guess right every time — so both forms are stated outright and everything
/// else is refused at build time, by `SurfaceLayoutCheck`, using this same
/// parser. One parser rather than two is the point: a value the check accepts
/// and the renderer cannot draw would be the worst of both.
enum SurfaceMeter {
    /// `0…1` as a bare number, or `0…100` written with a `%`. Out-of-range
    /// values are refused rather than clamped: a script printing 4880 meant
    /// something, and a bar pinned at full would hide that it meant it wrongly.
    static func fraction(from value: String) -> Double? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix("%") {
            guard let percent = Double(trimmed.dropLast().trimmingCharacters(in: .whitespaces)),
                  (0...100).contains(percent) else { return nil }
            return percent / 100
        }
        guard let fraction = Double(trimmed), (0...1).contains(fraction) else { return nil }
        return fraction
    }
}

/// A series of numbers read off one of a row's values.
///
/// Comma-separated text, because `SurfaceRow` is flat by construction — its
/// values are strings, and `SurfaceRows` refuses a JSON array outright since
/// there is no shape in a binding for one to land in. So a series makes the
/// same trade `file:$path` already makes: the string promises a shape, and the
/// host checks the promise against a real run rather than trusting it.
enum SurfaceSeries {
    /// The same bounds the kit's chart draws within: this parser exists to
    /// refuse, at build time, a series that renderer would not draw.
    static let minimumCount = KitChart.minimumCount
    static let maximumCount = KitChart.maximumCount

    static func values(from value: String) -> [Double]? {
        let parts = value.split(separator: ",", omittingEmptySubsequences: false)
        guard (minimumCount...maximumCount).contains(parts.count) else { return nil }
        var numbers: [Double] = []
        numbers.reserveCapacity(parts.count)
        for part in parts {
            guard let number = Double(part.trimmingCharacters(in: .whitespaces)),
                  number.isFinite else { return nil }
            numbers.append(number)
        }
        return numbers
    }
}
