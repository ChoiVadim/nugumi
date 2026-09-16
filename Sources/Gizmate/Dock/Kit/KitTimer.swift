import SwiftUI

/// The kit's readout of elapsed time (DESIGN.md §21): counts on the screen
/// from an instant an app's state holds, so a stopwatch redraws itself
/// rather than running a script every second, and shows tenths, which a
/// run per second never could.
///
/// tester1 round 15, request 6: "a stopwatch on the left edge with start,
/// stop and reset" was a python app whose onRefresh ran a script every
/// second while the panel was open, at whole seconds, because a view could
/// not count on its own.
///
/// `startedAt` is seconds since 1970 (python's `time.time()`), the instant
/// counting began; nil, from a null or absent state key, means stopped.
/// `elapsed` is the seconds counted before that instant, and the whole
/// reading while stopped. Start, stop and reset are the app's own buttons:
/// their operations write those two keys, and the readout follows state.
struct KitTimer: View {
    let startedAt: Double?
    let elapsed: Double

    /// Ten redraws a second while counting, none worth the name while
    /// stopped: the readout then changes only when state does.
    static let runningInterval: TimeInterval = 0.1
    private static let stoppedInterval: TimeInterval = 3600

    var body: some View {
        TimelineView(.periodic(from: .now, by: startedAt == nil ? Self.stoppedInterval : Self.runningInterval)) { context in
            Text(Self.readout(Self.total(at: context.date.timeIntervalSince1970, startedAt: startedAt, elapsed: elapsed)))
                .font(.system(size: 29, weight: .regular))
                .monospacedDigit()
                .foregroundStyle(FlowTheme.ink)
        }
        .accessibilityLabel(startedAt == nil ? "Stopped" : "Running")
    }

    /// The seconds to show at `now`: what was counted before, plus the time
    /// since counting began when it has. Never negative: a start instant in
    /// the future (a clock set back) reads as zero, not as a countdown.
    static func total(at now: Double, startedAt: Double?, elapsed: Double) -> Double {
        let before = elapsed.isFinite ? max(0, elapsed) : 0
        guard let startedAt, startedAt.isFinite else { return before }
        return before + max(0, now - startedAt)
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
}
