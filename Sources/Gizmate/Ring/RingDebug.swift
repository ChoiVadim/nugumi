import AppKit
import QuartzCore
import notify

/// Timing for the ring, off unless `GIZMATE_RING_DEBUG=1`. It logs through
/// `NSLog` with a `ring-debug` prefix: how long an open takes from the trigger
/// to the first frame, what each pick and each orbit costs, and how evenly the
/// main thread kept up with the display while the ring was open.
///
/// It also takes orders without real input, so the ring can be measured while
/// someone else is using the Mac (`notifyutil -p <name>`):
/// - `com.gizmate.ring.debug.toggle` opens the ring in the middle of a screen
///   the pointer is not on (or at `GIZMATE_RING_DEBUG_AT=x,y`), or closes it.
/// - `com.gizmate.ring.debug.point` rests a made-up pointer on the next ring
///   button, each time it is posted.
/// - `com.gizmate.ring.debug.sweep` walks a made-up pointer round the ring and
///   through every folder's fan.
@MainActor
enum RingDebug {
    static let enabled = ProcessInfo.processInfo.environment["GIZMATE_RING_DEBUG"] == "1"

    private struct Stat {
        var count = 0
        var total = 0.0
        var worst = 0.0
    }

    private static var started = CACurrentMediaTime()
    private static var stats: [String: Stat] = [:]
    private static var tokens: [Int32] = []

    /// The trigger: every `mark` after this reads as milliseconds since here.
    static func begin(_ what: String) {
        guard enabled else { return }
        started = CACurrentMediaTime()
        stats = [:]
        NSLog("ring-debug begin %@", what)
    }

    static func mark(_ what: String) {
        guard enabled else { return }
        NSLog("ring-debug +%.2f ms %@", (CACurrentMediaTime() - started) * 1000, what)
    }

    /// Runs `body`, adding its time to the tally under `key`.
    static func measure<T>(_ key: String, _ body: () -> T) -> T {
        guard enabled else { return body() }
        let start = CACurrentMediaTime()
        let value = body()
        let spent = (CACurrentMediaTime() - start) * 1000
        var stat = stats[key] ?? Stat()
        stat.count += 1
        stat.total += spent
        stat.worst = max(stat.worst, spent)
        stats[key] = stat
        return value
    }

    static func count(_ key: String, _ amount: Int = 1) {
        guard enabled else { return }
        stats[key, default: Stat()].count += amount
    }

    static func report(_ title: String) {
        guard enabled else { return }
        for (key, stat) in stats.sorted(by: { $0.key < $1.key }) {
            NSLog(
                "ring-debug %@ %@: n=%d total=%.2f ms mean=%.3f ms worst=%.2f ms",
                title, key, stat.count, stat.total, stat.count > 0 ? stat.total / Double(stat.count) : 0, stat.worst
            )
        }
        stats = [:]
    }

    /// Every view under `view`, itself included.
    static func viewCount(_ view: NSView?) -> Int {
        guard let view else { return 0 }
        return 1 + view.subviews.reduce(0) { $0 + viewCount($1) }
    }

    /// Where a debug open puts the ring: away from the pointer, so a click the
    /// person makes meanwhile lands on their own work and only dismisses it.
    static var openPoint: NSPoint {
        if let text = ProcessInfo.processInfo.environment["GIZMATE_RING_DEBUG_AT"] {
            let parts = text.split(separator: ",").compactMap { Double($0) }
            if parts.count == 2 { return NSPoint(x: parts[0], y: parts[1]) }
        }
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { !$0.frame.contains(pointer) } ?? NSScreen.screens.first
        return screen.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? .zero
    }

    /// The open ring, for `sweep`.
    static weak var current: RadialActionMenuController?
    /// A ring opened by `toggle` stays up through the person's own clicks and
    /// Escape elsewhere, which would otherwise end every measurement early.
    static var holdsOpen = false

    static func install(toggle: @escaping @MainActor (NSPoint) -> Void) {
        guard enabled, tokens.isEmpty else { return }
        listen("com.gizmate.ring.debug.toggle") {
            holdsOpen = true
            toggle(openPoint)
        }
        listen("com.gizmate.ring.debug.sweep") { current?.debugSweep() }
        listen("com.gizmate.ring.debug.point") { current?.debugPointAtNext() }
        NSLog("ring-debug listening")
    }

    private static func listen(_ name: String, _ action: @escaping @MainActor () -> Void) {
        var token: Int32 = 0
        notify_register_dispatch(name, &token, .main) { _ in
            MainActor.assumeIsolated { action() }
        }
        tokens.append(token)
    }
}

/// How evenly the main thread met the display while the ring was open: one
/// callback per refresh, so a gap of two refreshes is a frame the main thread
/// could not have produced. It says nothing about the window server's own
/// cost; `top -pid` on WindowServer during a sweep says that.
@MainActor
final class RingFrameMeter: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var gaps: [Double] = []
    private var refresh = 1.0 / 60
    var onFrame: (() -> Void)?

    func start(in view: NSView) {
        guard RingDebug.enabled, link == nil else { return }
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        refresh = link.duration > 0 ? link.duration : refresh
        let now = CACurrentMediaTime()
        if last > 0 { gaps.append(now - last) }
        last = now
        onFrame?()
    }

    func stop(_ title: String) {
        guard let link else { return }
        link.invalidate()
        self.link = nil
        let sorted = gaps.sorted()
        guard !sorted.isEmpty else { return }
        let late = sorted.filter { $0 > refresh * 1.5 }.count
        NSLog(
            "ring-debug %@ frames: n=%d refresh=%.1f ms p50=%.1f ms p95=%.1f ms worst=%.1f ms late=%d (%.1f%%)",
            title, sorted.count, refresh * 1000, sorted[sorted.count / 2] * 1000,
            sorted[min(sorted.count - 1, sorted.count * 95 / 100)] * 1000, (sorted.last ?? 0) * 1000,
            late, Double(late) / Double(sorted.count) * 100
        )
        gaps = []
        last = 0
    }
}
