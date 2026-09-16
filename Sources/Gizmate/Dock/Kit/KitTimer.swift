import SwiftUI
import GizmateToolAgentCore

/// The kit's readout of time (DESIGN.md §21): counts on the screen from an
/// instant an app's state holds, up from `startedAt` or down to `until`, so
/// a stopwatch or a countdown redraws itself rather than running a script
/// every second, and shows tenths, which a run per second never could.
///
/// tester1 round 15, request 6: "a stopwatch on the left edge with start,
/// stop and reset" was a python app whose onRefresh ran a script every
/// second while the panel was open, at whole seconds, because a view could
/// not count on its own. Round 18, request 5: "count down to the next top
/// of the hour" was a python tick every 30 seconds rewriting a badge, up
/// to 30 seconds stale and 2,880 runs a day, because the timer only
/// counted up and nothing fired at zero.
///
/// `startedAt` is seconds since 1970 (python's `time.time()`), the instant
/// counting began; nil, from a null or absent state key, means stopped.
/// `elapsed` is the seconds counted before that instant, and the whole
/// reading while stopped. `until` is the instant a countdown ends, seconds
/// since 1970 or an ISO 8601 date in state (`instant(from:)` reads both);
/// while it holds one the readout counts down to it and shows 0:00.0 from
/// then on, and `startedAt` and `elapsed` are not read. Start, stop and
/// reset are the app's own buttons: their operations write those keys,
/// and the readout follows state.
struct KitTimer: View {
    let startedAt: Double?
    let elapsed: Double
    var until: Double? = nil

    /// Ten redraws a second while counting, none worth the name while
    /// stopped: the readout then changes only when state does.
    static let runningInterval: TimeInterval = 0.1
    private static let stoppedInterval: TimeInterval = 3600

    var body: some View {
        if let until, until.isFinite {
            TimelineView(KitCountdownSchedule(end: Date(timeIntervalSince1970: until), interval: Self.runningInterval)) { context in
                readout(Self.remaining(at: context.date.timeIntervalSince1970, until: until))
            }
            .accessibilityLabel("Counting down")
        } else {
            TimelineView(.periodic(from: .now, by: startedAt == nil ? Self.stoppedInterval : Self.runningInterval)) { context in
                readout(Self.total(at: context.date.timeIntervalSince1970, startedAt: startedAt, elapsed: elapsed))
            }
            .accessibilityLabel(startedAt == nil ? "Stopped" : "Running")
        }
    }

    private func readout(_ seconds: Double) -> some View {
        Text(Self.readout(seconds))
            .font(.system(size: 29, weight: .regular))
            .monospacedDigit()
            .foregroundStyle(FlowTheme.ink)
    }

    /// The seconds to show at `now`: what was counted before, plus the time
    /// since counting began when it has. Never negative: a start instant in
    /// the future (a clock set back) reads as zero, not as a countdown.
    static func total(at now: Double, startedAt: Double?, elapsed: Double) -> Double {
        let before = elapsed.isFinite ? max(0, elapsed) : 0
        guard let startedAt, startedAt.isFinite else { return before }
        return before + max(0, now - startedAt)
    }

    /// The seconds left until `until` at `now`, and zero from then on.
    static func remaining(at now: Double, until: Double) -> Double {
        guard until.isFinite else { return 0 }
        return max(0, until - now)
    }

    /// m:ss.t under an hour, h:mm:ss.t from one on, in tenths, truncated
    /// rather than rounded so 0:59.96 reads 0:59.9 and not 0:60.0.
    static func readout(_ seconds: Double) -> String {
        let tenths = Int((max(0, seconds) * 10).rounded(.down))
        let hours = tenths / 36000, minutes = tenths / 600 % 60, whole = tenths / 10 % 60, tenth = tenths % 10
        return hours > 0
            ? String(format: "%d:%02d:%02d.%d", hours, minutes, whole, tenth)
            : String(format: "%d:%02d.%d", minutes, whole, tenth)
    }

    /// An instant as state may hold it: seconds since 1970 (python's
    /// time.time()), or an ISO 8601 date ("2026-09-17T08:00:00+09:00";
    /// with no offset, in the Mac's time zone; fractional seconds allowed,
    /// as python's isoformat() writes them). nil for null, absent, or
    /// anything else, which the timer reads as no countdown.
    static func instant(from value: GizmoValueV2?) -> Double? {
        guard let value else { return nil }
        if let number = value.numberValue { return number.isFinite ? number : nil }
        guard let text = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        for parser in isoParsers { if let date = parser.date(from: text) { return date.timeIntervalSince1970 } }
        return nil
    }

    /// With and without an offset, with and without fractional seconds;
    /// the fractional readers first, since the plain ones accept a
    /// fraction and drop it.
    private static let isoParsers: [ISO8601DateFormatter] = {
        let zoned: ISO8601DateFormatter.Options = [.withInternetDateTime]
        let local: ISO8601DateFormatter.Options = [.withFullDate, .withTime, .withDashSeparatorInDate, .withColonSeparatorInTime]
        return [zoned.union(.withFractionalSeconds), zoned, local.union(.withFractionalSeconds), local].map { options in
            let parser = ISO8601DateFormatter()
            parser.formatOptions = options
            parser.timeZone = .current
            return parser
        }
    }()
}

/// Ten entries a second until the instant, then one at it and no more: a
/// countdown that has ended redraws only when state changes, the way a
/// stopped stopwatch does.
struct KitCountdownSchedule: TimelineSchedule {
    let end: Date
    let interval: TimeInterval

    func entries(from start: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        let step = mode == .lowFrequency ? max(interval, 1) : interval
        let end = end
        return AnySequence(sequence(state: Optional(start)) { (next: inout Date?) -> Date? in
            guard let entry = next else { return nil }
            next = entry < end ? min(entry.addingTimeInterval(step), end) : nil
            return entry
        })
    }
}
